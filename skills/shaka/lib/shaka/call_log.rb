# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'time'
require_relative 'publication/failed_tests'
require_relative 'publication/phases'
require_relative 'stopwatch'

module Shaka
  # Appends one timing record per helper call to a local file, so a retrospective can
  # measure slow and failing steps. Records name the command, never its arguments, which
  # can hold private task text; a command may add the shape-checked tags below. Nothing
  # is uploaded, and a failed write never changes the command's result. The record is
  # written at exit, so a call that replaces this process, as a successful `shaka work`
  # launch does, leaves none.
  module CallLog
    VARIABLE = 'SHAKA_CALL_LOG'
    # Only these names are recorded, so a mistyped call cannot put an argument in the log.
    COMMANDS = %w[attention branch checkpoint claim claude-stop-hook comments companions configure description doctor
                  enforcement evidence finish finish-check guidance handoff help install issue-create merge
                  opening-verdict post-implementation pr pr-record prefix prompt recommendation record-qa reply repo
                  repos resolve review review-prompt reviewer seam squash-message stalls start timings trial ui-check
                  update-check usage walkthrough work workflow].freeze
    # Commands whose second word selects the operation; any other second word is an argument.
    # A test keeps them equal to each command's own list.
    OPERATIONS = { 'branch' => %w[check accept push], 'configure' => %w[settings],
                   'evidence' => %w[run bind verify guard],
                   'post-implementation' => %w[run publish], 'pr' => %w[watch], 'pr-record' => %w[report],
                   'prompt' => %w[show],
                   'repos' => %w[add refresh],
                   'review' => %w[run check record assess publish collapse],
                   'seam' => %w[check init pointer migrate private preview], 'timings' => %w[report],
                   'trial' => %w[prepare report], 'ui-check' => %w[compose], 'usage' => %w[publish collect] }.freeze
    # The fixed commands `evidence run` accepts; any other `--command` value is not recorded.
    CHECKS = %w[setup test validate validate_local trigger_hosted_ci].freeze
    # Task and reviewer values a command may add to its record; a validation run's `tree` is the
    # tested tree, which matches a commit's tree once that work is committed. A value is kept only when it
    # has its key's shape, so free text cannot reach the log through a tag. Issues and PRs
    # share one number space per repository, so `number` names either.
    TAGS = { 'repository' => %r{\A[A-Za-z0-9][\w.-]*/[\w.-]+\z}, 'number' => /\A[1-9]\d{0,9}\z/,
             'head' => /\A[0-9a-f]{40}\z/, 'tree' => /\A[0-9a-f]{40}\z/, 'provider' => /\A[a-z][a-z0-9-]*\z/,
             'model' => %r{\A[A-Za-z0-9][\w.:+/-]*\z}, 'effort' => /\A[a-z][a-z-]*\z/ }.freeze
    MAX_TAG_LENGTH = 100
    # The host's own session ID, so a retrospective can match each line to its chat. It stays in this
    # local file; nothing that publishes steps copies it.
    SESSION_VARIABLES = %w[CLAUDE_CODE_SESSION_ID CODEX_THREAD_ID].freeze
    SESSION = /\A[0-9a-f-]{36}\z/

    module_function

    def start(arguments, env: ENV)
      path = path(env)
      return unless path

      identity = identity(arguments).merge(session(env))
      started_at = Time.now.utc
      started = Stopwatch.start
      at_exit do
        append(path, { 'at' => started_at.iso8601, **identity, **tags, 'exit' => exit_status, **elapsed(started),
                       **extras })
      end
    end

    def session(env)
      value = SESSION_VARIABLES.lazy.map { |name| env[name] }.find { |id| id.is_a?(String) && SESSION.match?(id) }
      value ? { 'session' => value } : {}
    end

    # Adds the phases a validation command reported to this call's record, returning them when any were kept.
    def phases(list)
      list = Phases.sanitize(list)
      extras['phases'] = list unless list.empty?
    end

    # Adds the test classes a validation command reported as failing, returning them when any were kept.
    def failed_tests(list)
      list = FailedTests.sanitize(list)
      extras['failed_tests'] = list unless list.empty?
    end

    def extras = (@extras ||= {})

    # Adds each value that has its key's shape to this call's record and drops the rest.
    def tag(values)
      values.each do |key, value|
        text = shaped(key.to_s, value)
        tags[key.to_s] = key.to_s == 'number' ? text.to_i : text if text
      end
      nil
    end

    # Keeps values already tagged, so a command's own pull request outlasts any other it reads.
    def first_tag(values) = tag(values.reject { |key, _value| tags.key?(key.to_s) })

    def shaped(key, value)
      text = value.is_a?(Integer) ? value.to_s : value
      pattern = TAGS[key]
      text if pattern && matchable?(text) && text.match?(pattern)
    end

    # Refuses every String that `match?` raises on, an invalid or ASCII-incompatible
    # encoding, so a value given by a command never changes that command's result.
    def matchable?(text)
      text.is_a?(String) && text.length <= MAX_TAG_LENGTH && text.valid_encoding? && text.encoding.ascii_compatible?
    end

    def tags = (@tags ||= {})

    # Runs the block and returns its value with timing, including any supplied setup interval.
    def measure(started_at: Time.now.utc, started: Stopwatch.start)
      value = yield
      [value, { 'started_at' => started_at.iso8601, **elapsed(started) }]
    end

    def elapsed(started) = Stopwatch.elapsed(started)

    def path(env)
      value = env[VARIABLE].to_s
      return if value == 'off'
      return File.expand_path(value) unless value.empty?

      File.join(Dir.home, '.local', 'state', 'shaka', 'calls.jsonl')
    rescue ArgumentError
      nil
    end

    def identity(arguments)
      first, second = arguments
      words = [COMMANDS.include?(first) ? first : 'unknown']
      words << second if OPERATIONS.fetch(first, []).include?(second)
      record = { 'command' => words.join(' ') }
      check = arguments[arguments.index('--command').to_i + 1] if arguments.include?('--command')
      record['check'] = check if CHECKS.include?(check)
      record
    end

    def exit_status
      error = $! # rubocop:disable Style/SpecialGlobalVars
      return 0 unless error

      error.is_a?(SystemExit) ? error.status : 1
    end

    def append(path, record)
      FileUtils.mkdir_p(File.dirname(path), mode: 0o700)
      File.write(path, "#{JSON.generate(record)}\n", mode: 'a', perm: 0o600)
    rescue StandardError => e
      warn "shaka: call log not written: #{e.message}"
    end
  end
end
