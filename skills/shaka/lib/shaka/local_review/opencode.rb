# frozen_string_literal: true

require 'json'
require 'pathname'
require 'tmpdir'
require_relative '../error'

module Shaka
  # Runs a review through `opencode run`, pinned to OpenCode 2.1.0. The reviewer may only read files in
  # the export of the reviewed commit: every other tool, including shell, edits, web, and MCP, is denied.
  module LocalReviewOpencode
    FAMILY = 'opencode'
    READ_TOOLS = %w[read grep glob list].freeze
    # An empty config home keeps the user's global config, with its MCP servers, plugins, and instructions,
    # from loading: inline `"mcp":{}` merges into it rather than replacing it. Credentials from
    # `opencode auth login` live in the data directory and still load. `--standalone` starts a private
    # server, since the background service would not see this environment. Inherited config overrides are
    # cleared, since OpenCode reads them ahead of the config home.
    ENVIRONMENT = { 'OPENCODE_DISABLE_PROJECT_CONFIG' => 'true', 'OPENCODE_CONFIG_PROJECT_DISABLE' => 'true',
                    'OPENCODE_DISABLE_CLAUDE_CODE' => 'true', 'OPENCODE_DISABLE_AUTOUPDATE' => 'true',
                    'OPENCODE_CONFIG' => nil, 'OPENCODE_CONFIG_DIR' => nil, 'OPENCODE_CLI_CONFIG_CONTENT' => nil,
                    'OPENCODE_SESSION_ID' => nil }.freeze

    # Whether a PROVIDER/FAMILY reviewer key runs through OpenCode, whatever company its model is from.
    def self.reviewer?(identity) = identity.to_s.downcase.end_with?("/#{FAMILY}")

    # Reads reach only the commit export; without one the reviewer has no tools at all.
    def self.permissions(export)
      return { '*' => 'deny' } unless export

      { '*' => 'deny', **READ_TOOLS.to_h { [it, 'allow'] },
        'external_directory' => { '*' => 'deny', "#{export}/**" => 'allow' } }
    end

    # OpenCode treats the Git work tree around its directory as the project, whose files it reads without the
    # external_directory check, so a review never starts inside one.
    def self.work_tree!(*directories)
      directories.compact.each do |directory|
        tree = Pathname(File.realpath(directory)).ascend.find { File.exist?(File.join(it, '.git')) }
        next unless tree

        raise Error, "OpenCode review directory #{directory} is inside the Git work tree #{tree}; set TMPDIR outside it"
      end
    end

    def self.arguments(executable, model:, effort:)
      [executable, 'run', '--standalone', '--format', 'json', '--model', effort ? "#{model}##{effort}" : model]
    end

    private

    def opencode(prompt)
      executable = reviewer_executable('opencode')
      return missing('opencode') unless executable

      LocalReviewOpencode.work_tree!(@root, @options[:commit_export])
      output, stderr, status = opencode_process(executable, prompt)
      return failure("opencode run #{process_exit_reason(status)}", [stderr, output].join("\n")) unless status&.success?

      opencode_result(opencode_events(output), output)
    end

    # A provider refusal can arrive as an error event even when the process exits 0.
    def opencode_result(events, output)
      errors = events.select { |event| event['type'] == 'error' }.map { opencode_part(it, 'error', 'message') }
      return failure('opencode run reported an error', errors.join("\n")) unless errors.empty?

      opencode_report(events, output)
    end

    def opencode_process(executable, prompt)
      Dir.mktmpdir('shaka-opencode-config-') do |config_home|
        config = { 'permission' => LocalReviewOpencode.permissions(@options[:commit_export]), 'autoupdate' => false,
                   'share' => 'disabled' }
        # OpenCode takes its workspace from PWD before the process directory, so PWD names the neutral one.
        env = ENVIRONMENT.merge('XDG_CONFIG_HOME' => config_home, 'OPENCODE_CONFIG_CONTENT' => JSON.generate(config),
                                'PWD' => @root)
        args = LocalReviewOpencode.arguments(executable, model: @options.fetch(:model), effort:)
        reviewer_process(args, prompt, env:)
      end
    end

    # The review is the text of the last assistant message; earlier messages are steps between tool calls, so a
    # last message without text returns no review. Message IDs rise with time, so the highest is the last even
    # when OpenCode replays an earlier message's part after it.
    def opencode_report(events, output)
      texts = last_message_texts(events)
      review = texts.map { opencode_part(it, 'part', 'text') }.join
      return invalid('opencode run returned no review', output) if review.strip.empty?

      capture_opencode_session(texts.last['sessionID'])
      File.write(@report, review)
      nil
    end

    def last_message_texts(events)
      last = events.map { opencode_part(it, 'part', 'messageID') }.grep(String).max
      events.select { |event| opencode_text?(event) && opencode_part(event, 'part', 'messageID') == last }
    end

    def opencode_text?(event) = event['type'] == 'text' && opencode_part(event, 'part', 'text').is_a?(String)

    # One field of an event's object, or nil when the event holds something else there.
    def opencode_part(event, object, field) = (event[object][field] if event[object].is_a?(Hash))

    # Exporting the session can start OpenCode's background service with no deadline, so the review keeps only
    # the session ID and leaves usage UNKNOWN.
    def capture_opencode_session(session)
      @options[:usage] = "session:#{session}" if session.is_a?(String) && @options.fetch(:capture_usage, true)
    end

    def opencode_events(output)
      output.to_s.lines.filter_map do |line|
        event = JSON.parse(line)
        event if event.is_a?(Hash)
      rescue JSON::ParserError
        nil
      end
    end
  end
end
