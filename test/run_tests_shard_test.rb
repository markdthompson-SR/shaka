# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/run_tests_fixture'
require 'fileutils'
require 'json'

class RunTestsShardTest < Minitest::Test
  include RunTestsFixture

  INVALID_SHARDS = [
    ['--shard'], ['--shard', ''], ['--shard='], ['--shard', '0/2'],
    ['--shard', '3/2'], ['--shard', '1/2', '--shard', '2/2']
  ].freeze

  def setup
    @directory = Dir.mktmpdir('run-tests-shard').tap { FileUtils.mkdir_p(File.join(it, 'test')) }
    @marker = File.join(@directory, 'ran.txt')
    @durations = File.join(@directory, 'durations.json')
  end

  def teardown = FileUtils.remove_entry(@directory)

  def test_shards_cover_named_and_anonymous_classes_once_without_a_record
    files = %w[alpha beta gamma].map { |name| fixture(name, %w[one]) } +
            [anonymous_fixture, custom_runnable_fixture]
    outputs = run_all_shards(files, total: 2, workers: 2, env: { 'SEED' => '1' })

    assert_equal %w[alpha#one anon#anonymous beta#one custom#check gamma#one], tests_ran
    assert_match(%r{across 2 workers \(shard 1/2\), split by class name$}, outputs[0])
    assert_match(%r{across 2 workers \(shard 2/2\), split by class name$}, outputs[1])
  end

  def test_failing_custom_runnable_method_without_test_prefix_fails_its_shard
    files = [fixture('alpha', %w[one]), custom_runnable_fixture(failing: true)]
    statuses = (1..2).map { |index| run_tests(['--shard', "#{index}/2", *files], workers: 1, env: { 'SEED' => '1' }) }

    assert_equal({ false => 1, true => 1 }, statuses.map { it.last.success? }.tally)
    assert_includes statuses.map(&:first).join, 'custom check failed'
  end

  def test_shards_balance_by_recorded_durations_and_keep_anonymous_on_shard_one
    files = %w[alpha beta gamma].map { |name| fixture(name, %w[one]) } + [anonymous_fixture]
    File.write(@durations, '{"AlphaFixtureTest":20.0,"BetaFixtureTest":18.0,"GammaFixtureTest":1.0}')

    outputs = run_all_shards(files, total: 2, workers: 2)

    assert_equal %w[alpha#one anon#anonymous beta#one gamma#one], tests_ran
    assert_match(%r{\(shard 1/2\), balanced by recorded class times$}, outputs[0])
    assert_match(%r{\(shard 2/2\), balanced by recorded class times$}, outputs[1])
  end

  def test_equals_shard_flag_runs_the_named_shard_and_env_var_is_ignored
    files = %w[alpha beta].map { |name| fixture(name, %w[one]) }
    out_full, status_full = run_tests(files, workers: 1, env: { 'SHAKA_TEST_SHARD' => '1/2' })
    FileUtils.rm_f(@durations)
    out_eq, status_eq = run_tests(['--shard=2/2', *files], workers: 1)

    assert status_full.success? && status_eq.success?, "#{out_full}\n#{out_eq}"
    assert_equal %w[alpha#one beta#one beta#one], tests_ran
    refute_includes out_full, '(shard '
    assert_includes out_eq, '(shard 2/2)'
  end

  def test_empty_shard_succeeds_with_zero_runs
    files = %w[alpha beta].map { |name| fixture(name, %w[one]) }
    output, status = run_tests(['--shard', '5/5', *files], workers: 2)

    assert_predicate status, :success?, output
    assert_match(%r{^Total: 0 runs, 0 assertions, 0 failures, 0 errors, 0 skips across 2 workers \(shard 5/5\)}, output)
    refute_path_exists @marker
  end

  def test_sharded_run_keeps_shared_record_immutable_and_writes_durations_out
    %w[alpha beta gamma].each { |name| fixture(name, %w[one]) }
    original = '{"AlphaFixtureTest":10.0,"BetaFixtureTest":1.0,"GammaFixtureTest":1.0,"OldTest":1.0}'
    File.write(@durations, original)
    out_path = File.join(@directory, 'shard-1.json')

    output, status = run_tests(['--shard', '1/2'], workers: 1, env: { 'SHAKA_TEST_DURATIONS_OUT' => out_path })

    assert_predicate status, :success?, output
    assert_equal original, File.read(@durations)
    assert_equal %w[AlphaFixtureTest], JSON.parse(File.read(out_path)).keys
  end

  def test_sharded_run_without_durations_out_leaves_shared_record_unchanged
    %w[alpha beta].each { |name| fixture(name, %w[one]) }
    original = '{"AlphaFixtureTest":5.0,"BetaFixtureTest":4.0}'
    File.write(@durations, original)

    output, status = run_tests(['--shard', '2/2'], workers: 1)

    assert_predicate status, :success?, output
    assert_equal original, File.read(@durations)
  end

  def test_failing_shard_does_not_write_durations_out
    fixture('alpha', %w[one], failing: true)
    out_path = File.join(@directory, 'shard-1.json')

    output, status = run_tests(['--shard', '1/2'], workers: 1, env: { 'SHAKA_TEST_DURATIONS_OUT' => out_path })

    refute_predicate status, :success?, output
    refute_path_exists out_path
  end

  def test_invalid_shard_flags_fail_fast
    file = fixture('alpha', %w[one])
    INVALID_SHARDS.each { |args| refute_predicate run_tests([*args, file], workers: 1).last, :success?, args.inspect }
  end

  def test_nested_runner_subprocesses_do_not_mutate_outer_durations
    runner, default_record = copied_git_runner(seeded: '{"SeededTest":9.0}')
    outer = nested_runner_fixture(%w[alpha beta].map { fixture(it, %w[one]) }, runner:)
    out_path = File.join(@directory, 'outer-shard.json')

    output, status = run_tests(['--shard', '1/2', outer], workers: 1, runner:,
                                                          env: { 'SHAKA_TEST_DURATIONS_OUT' => out_path })

    assert_predicate status, :success?, output
    assert_equal %w[alpha#one beta#one], tests_ran
    refute_path_exists @durations
    assert_equal ['{"SeededTest":9.0}', %w[NestedCallerTest]],
                 [File.read(default_record), JSON.parse(File.read(out_path)).keys]
  end

  private

  def run_all_shards(files, total:, workers:, env: {})
    (1..total).map do |index|
      output, status = run_tests(['--shard', "#{index}/#{total}", *files], workers:, env:)

      assert_predicate status, :success?, output
      output
    end
  end
end
