# frozen_string_literal: true

require 'optparse'
require_relative '../call_log'
require_relative '../reviewer_settings'
require_relative 'directory'

module Shaka
  # `shaka review run`. A caller waits on its JSON, so an argument it cannot parse, such as
  # `--effort medium` passed as one word, answers with a setup failure, not just a stderr line.
  module LocalReviewRunCommand
    WINDOWS_PATH_ENV = %w[PATH TMPDIR].freeze

    def review_run
      parser = run_parser
      parser.parse!(@arguments)
      return 0.tap { puts parser } if @options[:help]
      raise OptionParser::InvalidArgument, "unexpected argument #{@arguments.first.inspect}" unless @arguments.empty?

      present(dispatch_run)
    rescue OptionParser::ParseError => e
      present(ReviewerSettings.attach(unparsed(e), model: @options[:model], effort: @options[:effort], notices: nil))
    end

    private

    def dispatch_run
      return dispatch('run') unless LocalReviewProcess.windows
      return dispatch('run') if @options[:settings_ref] && !@options[:root]

      dispatch_windows_run
    end

    # Shared settings and evidence readers also launch Git and inherit the CLI's working directory.
    def dispatch_windows_run
      environment = ENV.slice(*WINDOWS_PATH_ENV)
      @options[:setup_timing] = { started_at: Time.now.utc, started: Stopwatch.start }
      root = prepare_windows_paths
      LocalReviewDirectory.with_temporary(root) { |directory| dispatch_from(directory) }
    rescue Shaka::Error, SystemCallError, ArgumentError => e
      raise if @options[:git_working_directory]

      LocalReviewRunner.new(@options).run(setup_error: e)
    ensure
      WINDOWS_PATH_ENV.each { |key| ENV[key] = environment[key] }
    end

    def dispatch_from(directory)
      Dir.chdir(directory) do
        @options[:git_working_directory] = directory
        dispatch('run')
      end
    end

    def prepare_windows_paths
      absolutize_path_options
      root = LocalReviewDirectory.checkout(@options.fetch(:root))
      ENV['PATH'] = LocalReviewPathGuard.safe_path(ENV.fetch('PATH', ''), candidate_root: root, drop_candidate: true)
      prepare_reviewer_environment
      ENV['TMPDIR'] = LocalReviewDirectory.tempdir!(root)
      root
    end

    def prepare_reviewer_environment
      @options[:reviewer_environment] = { 'TMPDIR' => ENV.fetch('TMPDIR', nil) }
      home = ENV.fetch('CODEX_HOME', nil)
      return unless home

      # Anchor the same sessions path the usage reader builds. An empty home uses the caller's drive root.
      sessions = caller_path(File.join(home, 'sessions'))
      @options[:codex_usage_environment] = { 'CODEX_HOME' => File.dirname(sessions) }
      @options[:codex_sign_in_environment] = { 'CODEX_HOME' => LocalReviewCodexHome.real_home } unless home.empty?
    end

    def absolutize_path_options
      @options[:root] = File.realpath(@options.fetch(:root, Dir.pwd))
      @options[:description_file] = caller_path(@options[:description_file]) if @options[:description_file]
      # Windows resolves drive-relative paths against the caller's per-drive directory.
      @options[:ledger_directory] = File.dirname(File.expand_path(@options[:ledger])) if @options[:ledger]
    end

    def caller_path(path)
      return path if File.absolute_path?(path)
      return File.absolute_path(path) if path.start_with?('/', '\\') || path.match?(/\A[A-Za-z]:/)

      File.join(Dir.pwd, path)
    end

    def unparsed(error)
      { 'status' => 'not_completed', 'head' => @options[:head], 'reviewer' => @options[:reviewer],
        'attempted' => false, 'failure_stage' => 'setup_failure', 'skip_evidence' => 'not_eligible',
        'reason' => error.message }
    end

    def run_parser
      OptionParser.new do |flags|
        flags.banner = 'Usage: shaka review run --root DIR --base SHA --head SHA --reviewer ID'
        flags.separator '  --settings-ref requires --repository and --root.'
        %w[root base head reviewer effort model criteria-ref settings-ref repository description-file timeout-seconds
           ledger max-review-executions budget-reason].each do |key|
          flags.on("--#{key} VALUE") { |value| CallLog.tag(key => @options[key.tr('-', '_').to_sym] = value) }
        end
        flags.on('--used-hint REF', 'Record the hint_ref from shaka reviewer') { |value| @options[:used_hint] = value }
        flags.on('-h', '--help') { @options[:help] = true }
      end
    end
  end
end
