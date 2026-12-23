# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'cli_merge_fixture'
require_relative 'support/in_process_cli'
require 'fileutils'
require 'json'

class InProcessCliTest < Minitest::Test
  def setup
    @directory = Dir.mktmpdir('in-process-cli')
  end

  def teardown
    clear_caches
    FileUtils.remove_entry(@directory)
  end

  def test_restores_env_argv_io_git_memo_and_call_log_after_success_and_failure
    before = [$stdin, $stdout, $stderr, ARGV.dup]
    seed_caches
    ok = InProcessCli.run('prefix', '--help', env: { 'SHAKA_TEST_PROBE' => 'inside' })
    bad = InProcessCli.run('not-a-real-command', env: { 'SHAKA_TEST_PROBE' => 'bad' })

    assert_equal [true, false], [ok.last.success?, bad.last.success?]
    assert_equal before, [$stdin, $stdout, $stderr, ARGV]
    assert_nil ENV.fetch('SHAKA_TEST_PROBE', nil)
    assert_equal({ probe: :kept }, Shaka::Configuration::GitMemo.instance_variable_get(:@entries))
    assert_equal({ 'repository' => 'owner/repo', 'number' => 7 }, Shaka::CallLog.tags)
  end

  def test_fake_gh_runs_in_process_with_chdir_and_stdin
    skip 'POSIX fake gh interception only' if Gem.win_platform?

    write_fake_gh("#!/usr/bin/env ruby\nputs \"\#{Process.pid}|\#{Dir.pwd}|\#{STDIN.read}\"\n")
    sub = File.join(@directory, 'sub').tap { FileUtils.mkdir_p(it) }
    out, err, ok = InProcessCli::FakeGh.intercept do
      Open3.capture3({ 'PATH' => @directory }, 'gh', 'api', stdin_data: 'body', chdir: sub)
    end
    assert_equal [true, "#{Process.pid}|#{File.realpath(sub)}|body\n"], [ok.success?, out], err
  end

  def test_fake_gh_maps_abort_to_exit_status_one
    skip 'POSIX fake gh interception only' if Gem.win_platform?

    write_fake_gh("#!/usr/bin/env ruby\nabort \"bad:\#{Process.pid}:\#{STDIN.read}\"\n")
    _, err, failed = InProcessCli::FakeGh.intercept do
      Open3.capture3({ 'PATH' => @directory }, 'gh', '--fail', stdin_data: 'in')
    end
    assert_equal 1, failed.exitstatus
    assert_includes err, "bad:#{Process.pid}:in"
  end

  def test_shell_and_unsafe_ruby_gh_fall_through_to_subprocess
    skip 'POSIX shell and permissions required' if Gem.win_platform?

    path_env = { 'PATH' => "#{@directory}:#{ENV.fetch('PATH')}" }
    InProcessCli::FakeGh.intercept do
      write_fake_gh("#!/bin/sh\necho \"shell:$$\"\n")
      out, err, ok = Open3.capture3(path_env, 'gh')
      assert_equal [true, false], [ok.success?, out == "shell:#{Process.pid}\n"], err
      write_fake_gh("#!#{RbConfig.ruby}\nputs \"sub:\#{Process.pid}\"\nsystem('true')\n")
      out2, err2, ok2 = Open3.capture3(path_env, 'gh')
      assert_equal [true, false], [ok2.success?, out2 == "sub:#{Process.pid}\n"], err2
    end
  end

  def test_non_executable_path_qualified_gh_falls_through
    skip 'POSIX executable bit required' if Gem.win_platform?

    non_exec = File.join(@directory, 'gh')
    File.write(non_exec, "#!/usr/bin/env ruby\nputs 'nope'\n")
    File.chmod(0o644, non_exec)
    assert_nil InProcessCli::FakeGh.resolve_path(non_exec, nil)
  end

  def test_enabled_call_log_uses_real_subprocess_and_writes_before_return
    log = File.join(@directory, 'calls.jsonl')
    output, error, status = InProcessCli.run('prefix', '--help', env: { 'SHAKA_CALL_LOG' => log })

    assert_predicate status, :success?, error
    assert_includes output, 'Usage: shaka prefix'
    assert_path_exists log
    assert_equal 'prefix', JSON.parse(File.readlines(log).last).fetch('command')
  end

  private

  def seed_caches
    Shaka::Configuration::GitMemo.enable
    Shaka::Configuration::GitMemo.instance_variable_get(:@entries)[:probe] = :kept
    Shaka::CallLog.instance_variable_set(:@tags, {})
    Shaka::CallLog.tag(repository: 'owner/repo', number: 7)
  end

  def clear_caches
    Shaka::Configuration::GitMemo.disable
    Shaka::CallLog.instance_variable_set(:@tags, nil)
    Shaka::CallLog.instance_variable_set(:@extras, nil)
  end

  def write_fake_gh(source)
    path = File.join(@directory, 'gh')
    File.write(path, source)
    File.chmod(0o755, path)
    path
  end
end

# Verifies that InProcessCli matches real subprocess execution on representative merge outcomes.
class InProcessCliMergeParityTest < Minitest::Test
  include CliMergeFixture

  def test_refused_and_successful_merges_match_real_subprocess_execution
    skip 'CliMergeFixture uses POSIX extensionless fake gh' if Gem.win_platform?

    assert_merge_parity(merge_policy.merge('preference' => 'ask'), mutated: false)
    assert_merge_parity(merge_policy.merge('preference' => 'auto'), extra: CONFIRMED, mutated: true)
  end

  private

  def assert_merge_parity(policy, extra: [], mutated: false)
    sub = run_merge_in_mode(policy, extra, subprocess: true)
    fast = run_merge_in_mode(policy, extra, subprocess: false)

    assert_equal [sub[:exitstatus], sub[:out], sub[:err], mutated],
                 [fast[:exitstatus], fast[:out], fast[:err], fast[:mutated]]
    assert_equal mutated, sub[:mutated]
  end

  def run_merge_in_mode(policy, extra, subprocess:)
    with_merge_repository(policy) do |root, ref, mutation|
      args = ['merge', 'owner/repo', '1', '--root', root, '--ref', ref, '--head', HEAD, '--base', 'main',
              '--squash-message', File.join(root, 'message.json'), '--walkthrough', '17', *extra]
      env = { 'PATH' => "#{root}/fake-bin:#{ENV.fetch('PATH')}", 'MUTATION_FILE' => mutation }
      out, err, status = subprocess ? Open3.capture3(env, *COMMAND, *args) : InProcessCli.run(*args, env:)
      { exitstatus: status.exitstatus, out:, err:, mutated: File.exist?(mutation) }
    end
  end
end
