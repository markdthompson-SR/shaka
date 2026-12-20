# frozen_string_literal: true

require_relative 'test_helper'
require 'shaka/local_review'

# Starts and watches the reviewer stand-ins these tests stop.
module WindowsReviewProcesses
  private

  # A reviewer that records its pid and waits; returns once the pid is on disk.
  def start_reviewer(file)
    reviewer = Thread.new do
      capture(['File.write(ARGV[0], Process.pid.to_s); sleep 120', file], stdin_data: nil, timeout: 120)
    end
    reviewer.report_on_exception = false
    deadline = clock + 30
    sleep 0.1 until File.size?(file) || !reviewer.alive? || clock > deadline
    reviewer
  end

  def pid_file = @pid_file ||= File.join(Dir.mktmpdir('shaka-windows-review'), 'pid')

  def end_descendant
    Process.kill('KILL', Integer(File.read(pid_file))) if File.file?(pid_file)
  rescue Errno::ESRCH
    nil
  end

  # Whether PID is still alive after a few seconds' grace for an exit already under way.
  def running?(pid)
    deadline = clock + 5
    sleep 0.2 while Process.kill(0, pid) && clock <= deadline
    true
  rescue Errno::ESRCH
    false
  end

  def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

class WindowsReviewGitDirectoryTest < Minitest::Test
  PROCESS = Shaka::LocalReviewProcess
  RECORD_LAUNCH = 'require "json"; puts JSON.generate([File.realpath(Dir.pwd), Dir.children("."), ARGV])'

  def test_checkout_read_starts_outside_the_checkout_with_the_same_git_arguments
    assert_neutral_git_launch('status', '--porcelain', '--untracked-files=all') do |runner, git, args|
      runner.send(:capture, git, *args)
    end
  end

  def test_trusted_settings_read_uses_the_same_neutral_launch
    assert_neutral_git_launch('rev-parse', '--verify', 'HEAD') do |runner, _git, args|
      runner.send(:bounded_git, *args).first
    end
  end

  def test_candidate_temporary_directory_is_refused_before_settings_probe_launch
    tmpdir = ENV.fetch('TMPDIR', nil)
    with_candidate do |runner, root|
      ENV['TMPDIR'] = root
      error = assert_raises(Shaka::Error) do
        record_git_launch { runner.send(:bounded_git, '-C', root, 'rev-parse', '--verify', 'HEAD').first }
      end
      assert_includes error.message, 'inside the candidate checkout'
    end
  ensure
    ENV['TMPDIR'] = tmpdir
  end

  def test_cleanup_denial_keeps_git_timeout_message
    with_candidate(timeout: 1) do |runner, root|
      assert_output(nil, /Could not remove the temporary review Git directory/) do
        error = assert_raises(Shaka::Error) do
          with_denied_git_cleanup { record_git_launch('sleep 120') { runner.send(:bounded_git, '-C', root, 'status') } }
        end
        assert_equal 'git timed out after 1s', error.message
      end
    end
  end

  private

  def assert_neutral_git_launch(*command)
    with_candidate do |runner, root|
      git = runner.send(:git_executable)
      args = ['-C', root, *command]
      directory, entries, arguments = record_git_launch { yield runner, git, args }

      assert_equal [git, *args], arguments
      refute Shaka::LocalReviewExecutable.candidate_owned?(directory, root, windows: true),
             'expected Git to start outside the candidate checkout'
      assert_empty entries
      refute_path_exists directory, 'expected the temporary launch directory to be removed'
    end
  end

  def with_candidate(timeout: 30)
    Dir.mktmpdir('candidate checkout ') do |candidate|
      root = File.realpath(candidate)
      Dir.mkdir(File.join(root, '.git'))
      yield Shaka::LocalReviewRunner.new(root:, timeout_seconds: timeout), root
    end
  end

  def record_git_launch(script = RECORD_LAUNCH)
    original = PROCESS.method(:capture)
    windows = PROCESS.windows
    PROCESS.windows = true
    PROCESS.define_singleton_method(:capture) do |arguments, **options|
      original.call([RbConfig.ruby, '-e', script, '--', *arguments], **options)
    end
    JSON.parse(yield)
  ensure
    PROCESS.windows = windows
    PROCESS.define_singleton_method(:capture, original)
  end

  def with_denied_git_cleanup
    original = FileUtils.method(:remove_entry)
    retained = []
    FileUtils.define_singleton_method(:remove_entry, deny_git_cleanup(original, retained))
    yield
  ensure
    FileUtils.define_singleton_method(:remove_entry, original)
    retained.each { |directory| original.call(directory) }
  end

  def deny_git_cleanup(original, retained)
    lambda do |directory, *arguments|
      if File.basename(directory).start_with?('shaka-review-git-')
        retained << directory
        raise Errno::EACCES, directory
      end
      original.call(directory, *arguments)
    end
  end
end

# A real, benign Git checkout for Windows command tests, including when run on POSIX.
module WindowsReviewCheckout
  def setup
    @windows = Shaka::LocalReviewProcess.windows
    Shaka::LocalReviewProcess.windows = true
    use_native_test_path if Shaka::ExecutableFile.windows?
  end

  def teardown
    ENV['PATH'] = @original_path if @original_path
    Shaka::LocalReviewProcess.windows = @windows
  end

  private

  # Use the tools these checkout fixtures need. Scanning the hosted runner's
  # unrelated tool directories has intermittently crashed Windows Ruby.
  def use_native_test_path
    @original_path = ENV.fetch('PATH')
    system_root = ENV.fetch('SystemRoot')
    directories = [File.dirname(TEST_GIT), File.dirname(RbConfig.ruby), File.join(system_root, 'System32'), system_root]
    ENV['PATH'] = directories.uniq.join(File::PATH_SEPARATOR)
  end

  def with_review_checkout
    Dir.mktmpdir('candidate checkout ') do |directory|
      root = File.realpath(directory)
      yield root, create_review_checkout(root)
    end
  end

  def create_review_checkout(root)
    git(root, 'init', '--quiet')
    git(root, '-c', 'user.name=Review Fixture', '-c', 'user.email=review@example.test',
        'commit', '--quiet', '--allow-empty', '-m', 'Base')
    git(root, 'rev-parse', 'HEAD').strip
  end

  def git(root, *)
    output, error, status = Open3.capture3(TEST_GIT, '-C', root, *)
    assert_predicate status, :success?, error
    output
  end
end

class WindowsReviewLifecycleTest < Minitest::Test
  include WindowsReviewCheckout

  def test_early_setup_failure_keeps_requested_settings_and_home_relative_attempt_log
    with_review_checkout do |root, head|
      Dir.mktmpdir('review home ') do |home|
        with_slow_preflight do
          result = rejected_review(root, head, home)
          assert_setup_attempt(result, File.realpath(home))
        end
      end
    end
  end

  def test_literal_tilde_keeps_the_ledger_basename
    with_review_checkout do |root, head|
      Dir.mktmpdir('review ledger parent ') do |parent|
        home = File.join(File.realpath(parent), 'home')
        Dir.mkdir(home)

        result = rejected_review(root, head, home, ledger: '~')

        assert_equal 'retained', result.fetch('timing_retention')
        assert_equal File.join(File.dirname(home), '~.attempts.jsonl'), result.fetch('attempt_log')
        assert_path_exists result.fetch('attempt_log')
      end
    end
  end

  private

  def with_slow_preflight
    original = Shaka::LocalReviewDirectory.method(:tempdir!)
    Shaka::LocalReviewDirectory.define_singleton_method(:tempdir!) do |root|
      sleep 0.15
      original.call(root)
    end
    yield
  ensure
    Shaka::LocalReviewDirectory.define_singleton_method(:tempdir!, original)
  end

  def rejected_review(root, head, home, ledger: '~/ledger.json')
    environment = ENV.slice('HOME', 'TMPDIR')
    ENV['HOME'] = home
    ENV['TMPDIR'] = root
    command = %W[run --root #{root} --base #{head} --head #{head} --criteria-ref #{head} --reviewer codex
                 --ledger #{ledger} --model gpt-6.2-sol --effort medium]
    output, = capture_io { assert_equal 1, Shaka::LocalReview.run(command) }
    JSON.parse(output)
  ensure
    %w[HOME TMPDIR].each { |key| ENV[key] = environment[key] }
  end

  def assert_setup_attempt(result, home)
    assert_includes result.fetch('reason'), 'inside the candidate checkout'
    assert_equal 'retained', result.fetch('timing_retention')
    assert_equal File.join(home, 'ledger.json.attempts.jsonl'), result.fetch('attempt_log')
    attempt = JSON.parse(File.read(result.fetch('attempt_log')))
    assert_equal %w[gpt-6.2-sol medium], attempt.values_at('requested_model', 'requested_effort')
    assert_operator attempt.fetch('duration_ms'), :>=, 150
    refute attempt.fetch('attempted')
  end
end

class WindowsReviewCompletionTest < Minitest::Test
  include WindowsReviewCheckout

  THREAD = '00000000-0000-0000-0000-000000000127'
  STAND_IN = <<~'RUBY'
    report, head, effort, thread = ARGV
    File.write(report, "REVIEWED #{head} BY openai/codex EFFORT #{effort} FINDINGS 0\n")
    puts JSON.generate(type: 'thread.started', thread_id: thread)
    puts JSON.generate(paths: ENV.values_at('CODEX_HOME', 'TMPDIR'))
  RUBY

  def test_completed_review_keeps_relative_paths_and_restores_the_invocation_environment
    with_review_checkout do |root, head|
      Dir.mktmpdir('review inputs ') do |inputs|
        File.write(File.join(inputs, 'goal.md'), 'Benign review goal')
        relative = "../#{File.basename(inputs)}"
        with_relative_codex_home(root, inputs, relative) do |session|
          result = completed_review(root, completed_review_command(head, relative))
          assert_completed_review(result, inputs, session)
        end
      end
    end
  end

  private

  def with_relative_codex_home(root, inputs, relative)
    previous = ENV.fetch('CODEX_HOME', nil)
    drive = root[/\A[A-Za-z]:/] if Shaka::ExecutableFile.windows?
    ENV['CODEX_HOME'] = "#{drive}#{relative}"
    yield write_caller_session(inputs)
  ensure
    ENV['CODEX_HOME'] = previous
  end

  def write_caller_session(inputs)
    directory = File.join(File.realpath(inputs), 'sessions', '2026', '01', '01')
    FileUtils.mkdir_p(directory)
    session = File.join(directory, "rollout-#{THREAD}.jsonl")
    File.write(session, "#{JSON.generate(type: 'session_meta', payload: { id: THREAD })}\n")
    session
  end

  def assert_completed_review(result, inputs, session)
    assert_equal 'completed', result.fetch('status')
    assert_equal File.join(File.realpath(inputs), 'ledger.json.attempts.jsonl'), result.fetch('attempt_log')
    assert_equal File.realpath(session), File.realpath(result.fetch('usage'))
  end

  def completed_review_command(head, relative)
    %W[run --root . --base #{head} --head #{head} --criteria-ref #{head} --reviewer codex
       --description-file #{relative}/goal.md --ledger #{relative}/ledger.json]
  end

  def completed_review(root, command)
    path_keys = %w[PATH TMPDIR CODEX_HOME]
    environment = ENV.slice(*path_keys)
    with_reviewer_stand_in do
      Dir.chdir(root) do
        output, = capture_io { assert_equal 0, Shaka::LocalReview.run(command) }
        assert_equal root, File.realpath(Dir.pwd)
        assert_equal environment, ENV.slice(*path_keys)
        JSON.parse(output)
      end
    end
  end

  def with_reviewer_stand_in
    cli = Shaka::LocalReviewCli
    original = cli.instance_method(:reviewer_process)
    cli.define_method(:reviewer_executable) { |_name| RbConfig.ruby }
    cli.define_method(:reviewer_process, reviewer_stand_in(original))
    yield
  ensure
    cli.remove_method(:reviewer_process)
    cli.remove_method(:reviewer_executable)
  end

  def reviewer_stand_in(original)
    paths = ENV.values_at('CODEX_HOME', 'TMPDIR')
    proc do |_args, prompt, env: {}|
      raise 'Relative review description was lost' unless prompt.include?('Benign review goal')

      effort = @options.fetch(:effort, 'UNKNOWN')
      command = [RbConfig.ruby, '-rjson', '-e', STAND_IN, '--', @report, @options.fetch(:head), effort, THREAD]
      result = original.bind_call(self, command, prompt, env:)
      raise 'Caller paths changed for the reviewer process' unless JSON.parse(result.first.lines.last)['paths'] == paths

      result
    end
  end
end

class WindowsReviewSettingsDirectoryTest < Minitest::Test
  include WindowsReviewCheckout

  def test_empty_codex_home_anchors_usage_to_the_invocation_drive
    previous = ENV.fetch('CODEX_HOME', nil)
    ENV['CODEX_HOME'] = ''
    command = Shaka::LocalReview.new([])
    command.send(:prepare_reviewer_environment)
    options = command.instance_variable_get(:@options)

    assert_equal File.absolute_path('/'), options.dig(:codex_usage_environment, 'CODEX_HOME')
    assert_nil options[:codex_sign_in_environment]
  ensure
    ENV['CODEX_HOME'] = previous
  end

  def test_checkout_root_preserves_realpath_resolution_through_a_directory_link
    with_review_checkout do |root, head|
      Dir.mktmpdir('review invocation ') do |invocation|
        Dir.mkdir(File.join(root, 'subdirectory'))
        link_fixture(File.join(root, 'subdirectory'), File.join(invocation, 'linked'))
        assert_linked_checkout(invocation, root, head)
      end
    end
  end

  def test_review_launched_from_checkout_keeps_settings_git_probes_outside
    with_review_checkout do |root, head|
      calls = probes_from_checkout(root, review_command(head, '--criteria-ref'))
      assert_neutral_probe(calls, root, '--absolute-git-dir')
    end
  end

  def test_settings_bound_review_starts_evidence_git_outside_the_checkout
    with_review_checkout do |root, head|
      calls = probes_from_checkout(root, review_command(head, '--settings-ref') + %w[--repository test/candidate])
      assert_neutral_probe(calls, root, 'read-tree')
    end
  end

  private

  def link_fixture(target, link)
    File.symlink(target, link)
  rescue NotImplementedError, Errno::EACCES, Errno::EPERM
    skip 'requires directory symbolic links'
  end

  def assert_linked_checkout(invocation, root, head)
    Dir.chdir(invocation) do
      skip 'requires realpath to resolve the link before the parent' unless File.realpath('linked/..') == root

      command = %W[run --root linked/.. --base #{head} --head #{'a' * 40} --reviewer codex]
      output, = capture_io { assert_equal 1, Shaka::LocalReview.run(command) }
      assert_includes JSON.parse(output).fetch('reason'), "Checkout HEAD is #{head}"
    end
  end

  def assert_neutral_probe(calls, root, option)
    probes = calls.select { |_location, arguments| arguments.first(2) == ['-C', root] }
    assert probes.any? { |_location, arguments| arguments.include?(option) }, "expected Git probe #{option}"
    probes.each do |probe|
      refute Shaka::LocalReviewExecutable.candidate_owned?(probe.first, root, windows: true),
             'expected Git probe to start outside the checkout'
    end
  end

  def review_command(head, reference)
    %W[run --root . --base #{head} --head #{'a' * 40} #{reference} #{head} --reviewer codex]
  end

  def probes_from_checkout(root, command)
    original = Open3.method(:capture3)
    calls = []
    Open3.define_singleton_method(:capture3, git_recorder(original, calls))
    Dir.chdir(root) do
      capture_io { assert_equal 1, Shaka::LocalReview.run(command) }
      assert_equal root, File.realpath(Dir.pwd)
    end
    calls
  ensure
    Open3.define_singleton_method(:capture3, original)
  end

  def git_recorder(original, calls)
    lambda do |*arguments, **options|
      command = arguments.first.is_a?(Hash) ? arguments.drop(1) : arguments
      if %w[git git.exe].include?(File.basename(command.first.to_s).downcase)
        calls << [File.realpath(options.fetch(:chdir, Dir.pwd)), command.drop(1)]
      end
      original.call(*arguments, **options)
    end
  end
end

# Native Windows has no process groups, so a reviewer or its Git starts in Shaka's own group and
# a job object ends it. These run the Windows branch here; the hosted windows job runs it for real.
class WindowsLocalReviewTest < Minitest::Test
  include WindowsReviewProcesses

  def setup
    @windows = Shaka::LocalReviewProcess.windows
    Shaka::LocalReviewProcess.windows = true
  end

  def teardown
    Shaka::LocalReviewProcess.windows = @windows
  end

  def test_capture_starts_without_a_process_group
    script = 'print $stdin.read.upcase, " ", Process.respond_to?(:getpgid) ? Process.getpgid(0) : 0; exit 3'
    output, _error, status = capture([script], stdin_data: 'diff', timeout: 30)

    assert_equal 3, status.exitstatus
    text, group = output.split
    assert_equal 'DIFF', text
    assert_equal Process.getpgid(0), Integer(group) unless windows_host?
  end

  def test_an_interrupted_capture_ends_the_reviewer
    reviewer = start_reviewer(pid_file)
    reviewer.raise(Interrupt)

    assert_raises(Interrupt) { reviewer.join(15) }
    refute running?(Integer(File.read(pid_file))), 'the reviewer outlived the interrupt'
  ensure
    end_descendant
  end

  def test_an_error_during_capture_ends_the_reviewer
    reviewer = start_reviewer(pid_file)
    reviewer.raise(IOError, 'stream failed')

    assert_raises(IOError) { reviewer.join(15) }
    refute running?(Integer(File.read(pid_file))), 'the reviewer outlived the error'
  ensure
    end_descendant
  end

  # A second stop would find the job already closed and report a limitation the first stop avoided.
  def test_a_windows_capture_stops_its_check_only_once
    stops = []
    check = Object.new
    check.define_singleton_method(:stop) { (stops << :stop) && nil }
    capture = Shaka::LocalReviewWindowsCapture.new
    capture.instance_variable_set(:@check, check)
    2.times { capture.send(:stop) }

    assert_equal [:stop], stops
  end

  # Git's blob sizes count bytes, so a Windows text-mode pipe that rewrote line endings broke the
  # commit export on the hosted job.
  def test_capture_passes_line_endings_through_both_ways
    script = '$stdin.binmode; $stdout.binmode; print $stdin.read.bytesize, "|a\\r\\nb\\n"'
    output, _error, status = capture([script], stdin_data: "x\ny\n", timeout: 30)

    assert_predicate status, :success?
    assert_equal "4|a\r\nb\n", output
  end

  # Off Windows no job exists, as when adoption fails there, so the stop ends the live leader
  # through Ruby's handle and says what it could not cover.
  def test_timeout_without_a_job_ends_the_leader_and_reports_the_limit
    skip 'Windows adopts the reviewer into a job' if windows_host?

    started = clock
    status = nil
    assert_output(nil, /no Windows job ended this check/) do
      _output, _error, status = capture(['sleep 120'], stdin_data: nil, timeout: 1)
    end

    assert_nil status
    assert_operator clock - started, :<, 30
  end

  # The leader has exited and been reaped, so its pid may already name an unrelated process.
  def test_drain_timeout_sends_nothing_to_the_reaped_leader
    signals = with_recorded_kills do
      _output, _error, status = capture([LEAVE_DESCENDANT, pid_file], stdin_data: nil, timeout: 30)

      assert_instance_of Shaka::LocalReviewProcess::DrainTimeout, status
    end

    assert_empty signals
  ensure
    end_descendant
  end

  # Only the job still names a descendant whose leader exited, as a reviewer's helper can be.
  def test_windows_drain_timeout_ends_the_descendant
    skip 'needs Windows job objects' unless windows_host?

    _output, _error, status = capture([LEAVE_DESCENDANT, pid_file], stdin_data: nil, timeout: 30)

    assert_instance_of Shaka::LocalReviewProcess::DrainTimeout, status
    refute running?(Integer(File.read(pid_file))), 'the descendant outlived the stop'
  end

  # The sleep lets the job hold the leader before it starts a descendant.
  LEAVE_DESCENDANT = <<~RUBY
    sleep 1
    pid = spawn(RbConfig.ruby, '-e', 'sleep 120')
    File.write(ARGV.fetch(0), pid.to_s)
  RUBY

  private

  def capture(script, stdin_data:, timeout:)
    Shaka::LocalReviewProcess.capture([RbConfig.ruby, '-e', *script], stdin_data:, chdir: Dir.tmpdir, timeout:)
  end

  def with_recorded_kills
    signals = []
    original = Process.method(:kill)
    Process.define_singleton_method(:kill) { |*call| signals << call }
    yield
    signals
  ensure
    Process.define_singleton_method(:kill, original)
  end

  def windows_host? = Shaka::ExecutableFile.windows?
end
