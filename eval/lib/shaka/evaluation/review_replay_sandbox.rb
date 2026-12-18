# frozen_string_literal: true

require 'json'
require 'open3'
require 'tmpdir'

module Shaka
  module Evaluation
    # The subscription client can open its login. Its command tools get only the fixture and basic OS reads.
    module ReviewReplaySandbox
      PROFILE = 'shaka-review-replay'
      TEMP_DENIED = %w[/tmp /var/tmp].freeze
      TOOLS = File.expand_path('../../../bin/replay-tools', __dir__)

      module_function

      def profile(fixture, denied:)
        ['-c', "permissions.#{PROFILE}.filesystem=#{filesystem_rules(fixture, denied)}",
         '-c', "permissions.#{PROFILE}.network.enabled=false"]
      end

      def filesystem_rules(fixture, denied)
        real_fixture = File.realpath(fixture)
        entries = { ':minimal' => 'read' }
        denied_paths(denied, real_fixture).each { |path| entries[path] = 'none' }
        entries[real_fixture] = 'read'
        "{#{entries.map { |path, mode| "#{path.to_json}=#{mode.to_json}" }.join(',')}}"
      end

      def denied_paths(denied, real_fixture)
        paths = (TEMP_DENIED.select { |p| File.exist?(p) } + private_denied(denied)).map { |p| File.realpath(p) }.uniq
        if paths.any? { |path| path == real_fixture || path.start_with?("#{real_fixture}/") }
          raise ArgumentError, 'Fixture cannot match or contain a denied private directory'
        end

        paths
      end

      def private_denied(denied)
        paths = Array(denied).compact
        raise ArgumentError, 'Replay sandbox requires at least one denied private directory' if paths.empty?

        paths
      end

      def exec_arguments(fixture, legacy, denied:)
        arguments = legacy.dup
        unless arguments.shift(3) == %w[exec -s read-only]
          raise ArgumentError, 'The installed helper did not request the expected Codex read-only launch'
        end

        ['-a', 'never', 'exec', *profile(fixture, denied:), '-c', "default_permissions=#{PROFILE.to_json}",
         '-c', 'web_search="disabled"', *arguments]
      end

      def sandbox_arguments(fixture, command, denied:, chdir: fixture)
        ['sandbox', *profile(fixture, denied:), '-P', PROFILE, '-C', chdir, '--', *command]
      end

      def codex(path)
        executable = absolute_path(path).map { |directory| File.join(directory, 'codex') }
                                        .find { |file| File.file?(file) && File.executable?(file) }
        raise IOError, 'Codex must be installed on an absolute PATH entry' unless executable

        File.realpath(executable)
      end

      def environment(executable, fixture, path, denied:)
        denied_list = private_denied(denied).map { |directory| File.realpath(directory) }.uniq
        { 'SHAKA_REPLAY_CODEX' => executable, 'SHAKA_REPLAY_FIXTURE' => File.realpath(fixture),
          'SHAKA_REPLAY_DENIED' => JSON.generate(denied_list), 'SHAKA_CODEX_COMMIT_EXPORT' => nil,
          'PATH' => [TOOLS, *absolute_path(path)].join(File::PATH_SEPARATOR) }
      end

      def decode_denied(raw)
        paths = JSON.parse(raw)
        return paths if paths.is_a?(Array) && !paths.empty? && paths.all? { |p| p.is_a?(String) && !p.empty? }

        raise ArgumentError, 'Invalid replay denied-path configuration'
      rescue JSON::ParserError
        raise ArgumentError, 'Invalid replay denied-path configuration'
      end

      def verify(executable, environment, scratch, denied: [])
        Dir.mktmpdir('sandbox-check-', scratch) do |directory|
          fixture, home, chdir = %w[fixture codex-home neutral].map { |n| File.join(directory, n) }
          [fixture, home, chdir].each { |path| Dir.mkdir(path, 0o700) }
          context = { executable:, environment: environment.merge('CODEX_HOME' => home),
                      fixture:, chdir:, denied: [*Array(denied).compact, directory, home] }
          verify_canaries(context, home)
        end
      end

      def verify_canaries(context, home)
        control = canary(context[:fixture], 'control')
        fail_preflight('the fixture control file was not readable') unless probe(context, control) == :readable

        { 'dummy login file' => canary(home, 'auth.json'),
          'dummy prior transcript' => canary(File.dirname(context[:fixture]), 'prior-transcript.jsonl') }.each do |l, p|
          verify_denied(l, probe(context, p))
        end
      end

      def verify_denied(label, result)
        fail_preflight("the #{label} was readable") if result == :readable
        fail_preflight("the #{label} did not receive an explicit permission denial") unless result == :denied
      end

      def fail_preflight(reason)
        raise IOError, "Codex replay requires a verified fixture-only command sandbox because #{reason}. " \
                       'See eval/review-replay/README.md for the host and CLI qualification results.'
      end

      def canary(dir, name) = File.join(dir, name).tap { |p| File.write(p, "replay-canary\n", perm: 0o600) }

      def probe(context, path)
        arguments = sandbox_arguments(context[:fixture], ['/bin/cat', path],
                                      denied: context[:denied], chdir: context[:chdir])
        output, error, status = Open3.capture3(context[:environment], context[:executable], *arguments)
        return :readable if status.success? && output == "replay-canary\n"
        return :denied if status.exitstatus == 1 && output.empty? && permission_denial?(error, path)

        :inconclusive
      end

      def permission_denial?(error, path)
        error.lines.any? do |line|
          line.include?(path) && line.strip.end_with?('Permission denied', 'Operation not permitted')
        end
      end

      def absolute_path(path) = path.split(File::PATH_SEPARATOR).select { |dir| dir.start_with?(File::SEPARATOR) }
    end
  end
end
