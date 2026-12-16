# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'open3'

class RunTestsChangedTest < Minitest::Test
  def setup
    @root = Dir.mktmpdir('run-tests-changed')
    @scratch = Dir.mktmpdir('selection-log')
    FileUtils.mkdir_p(File.join(@root, 'test'))
    write_test('Alpha')
    write_test('Beta')
    commit_base(@root)
  end

  def teardown
    FileUtils.rm_rf([@root, @scratch])
  end

  def test_the_runner_runs_nothing_when_no_test_reads_the_change
    write_unreferenced_page

    assert_equal "No test reads the changed files\n", run_managed('select-empty')
  end

  def test_standalone_failure_still_reports_failing_test_classes
    write_test('Alpha', assertion: "flunk 'sample failure'")

    log = File.join(@scratch, 'phases.jsonl')
    output, status = run_runner(log, managed: false)

    assert_equal 1, status.exitstatus, output
    assert_equal({ 'failed_tests' => ['AlphaTest'] }, JSON.parse(File.read(log)))
  end

  def test_standalone_failure_leaves_a_hard_link_to_a_tracked_file_untouched
    skip 'Hard-link probe requires a POSIX filesystem' if Gem.win_platform?

    tracked = File.join(@root, 'test/beta_test.rb')
    original = File.binread(tracked)
    log = File.join(@scratch, 'phases.jsonl')
    File.link(tracked, log)
    write_test('Alpha', assertion: "flunk 'sample failure'")
    output, status = run_runner(log, managed: false)

    assert_equal 1, status.exitstatus, output
    assert_equal original, File.binread(tracked)
  end

  def test_standalone_fallback_keeps_its_existing_output
    File.write(File.join(@root, 'unmapped.txt'), "Unknown input\n")
    log = File.join(@scratch, 'phases.jsonl')

    output, status = run_runner(log, managed: false)

    assert_predicate status, :success?, output
    assert_equal "Running the whole suite\n", output.lines.first
    refute_path_exists log
  end

  def test_a_scoped_run_reports_selection_and_only_runs_the_reachable_test
    File.open(File.join(@root, 'test/alpha_test.rb'), 'a') { |file| file.puts '# changed' }

    output = run_managed('select-scoped')

    assert_includes output, 'Running 1 test files the change can reach'
    assert_includes output, 'Total: 1 runs'
  end

  def test_an_unmapped_change_reports_the_reason_and_runs_both_tests
    File.write(File.join(@root, 'unmapped.txt'), "Unknown input\n")

    output = run_managed('select-full-unmapped')

    assert_includes output, 'Running the whole suite (change cannot be mapped to tests: "unmapped.txt")'
    assert_includes output, 'Total: 2 runs'
  end

  def test_a_managed_run_of_the_full_suite_reports_that_it_was_requested
    output = run_managed('select-full-requested', selection: [])

    assert_includes output, 'Total: 2 runs'
  end

  private

  def write_unreferenced_page
    FileUtils.mkdir_p(File.join(@root, 'internal'))
    File.write(File.join(@root, 'internal/notes.md'), "# Notes\n")
  end

  def write_test(name, assertion: 'assert true')
    File.write(File.join(@root, "test/#{name.downcase}_test.rb"), <<~RUBY)
      require 'minitest/autorun'
      class #{name}Test < Minitest::Test
        def test_example = #{assertion}
      end
    RUBY
  end

  def run_managed(expected_phase, selection: %w[--changed main])
    log = File.join(@scratch, 'phases.jsonl')
    output, status = run_runner(log, selection:)

    assert_predicate status, :success?, output
    entry = JSON.parse(File.read(log))
    assert_equal expected_phase, entry.fetch('phase')
    assert_operator entry.fetch('duration_ms'), :>=, 0
    output
  end

  def run_runner(log, managed: true, selection: %w[--changed main])
    command = ['bundle', 'exec', RbConfig.ruby, File.join(@root, 'bin/run-tests'), *selection]
    environment = runner_environment(log)
    environment['SHAKA_MANAGED_PHASE_LOG'] = log if managed
    Open3.capture2e(environment, *command, chdir: @root)
  end

  def runner_environment(log)
    { 'SHAKA_PHASE_LOG' => log, 'SHAKA_TEST_WORKERS' => '1',
      'SHAKA_TEST_DURATIONS' => File.join(@scratch, 'durations.json'),
      'BUNDLE_GEMFILE' => File.expand_path('../Gemfile', __dir__) }
  end

  def commit_base(root)
    %w[bin/run-tests test/support/changed_tests.rb test/support/worker_plan.rb].each do |path|
      FileUtils.mkdir_p(File.join(root, File.dirname(path)))
      FileUtils.cp(File.expand_path("../#{path}", __dir__), File.join(root, path))
    end
    [%w[init --quiet --initial-branch=main], %w[add .], %w[commit --quiet -m base]].each do |args|
      system('git', '-C', root, '-c', 'user.name=Test', '-c', 'user.email=test@example.com',
             '-c', 'commit.gpgsign=false', *args, exception: true)
    end
  end
end
