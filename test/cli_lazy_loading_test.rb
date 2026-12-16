# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/fake_command'
require 'json'

# Shared subprocess probes for verifying lazy module loading in isolation.
module LazyLoadProbe
  LIB_DIR = File.expand_path('../skills/shaka/lib', __dir__)
  SHAKA_SCRIPT = File.expand_path('../skills/shaka/scripts/shaka.rb', __dir__)
  ENV_BASE = { 'SHAKA_CALL_LOG' => 'off', 'SHAKA_NOTICES' => 'off' }.freeze
  LOADED_MARKER = '__SHAKA_LOADED__='

  def loaded_after(code)
    script = <<~RUBY
      require 'json'
      #{code}
      prefix = "#{LIB_DIR}/"
      puts JSON.generate($LOADED_FEATURES.select { it.start_with?(prefix) }.map { it.delete_prefix(prefix) }.sort)
    RUBY
    output, error, status = Open3.capture3(ENV_BASE, RbConfig.ruby, '--disable-gems', '-I', LIB_DIR, '-e', script)
    assert_predicate status, :success?, error
    JSON.parse(output)
  end

  def loaded_by_cli(*, env: {})
    output, error, status = Open3.capture3(ENV_BASE.merge(env), RbConfig.ruby, '--disable-gems', '-e', cli_probe_script,
                                           SHAKA_SCRIPT, *)
    assert_predicate status, :success?, error
    [parse_loaded_marker(error), output]
  end

  def cli_probe_script
    <<~RUBY
      require 'json'
      prefix = "#{LIB_DIR}/"
      at_exit do
        files = $LOADED_FEATURES.select { it.start_with?(prefix) }.map { it.delete_prefix(prefix) }.sort
        $stderr.puts "#{LOADED_MARKER}\#{JSON.generate(files)}"
      end
      load ARGV.shift
    RUBY
  end

  def parse_loaded_marker(error)
    line = error.lines.find { it.start_with?(LOADED_MARKER) }
    refute_nil line, "Missing loaded-features probe output: #{error}"
    JSON.parse(line.delete_prefix(LOADED_MARKER))
  end
end

# Verifies that requiring and dispatching through Shaka::Subcommands loads only the invoked subcommand.
class SubcommandsLazyLoadingTest < Minitest::Test
  include LazyLoadProbe

  ISOLATED_SUBCOMMAND_PROBE = <<~RUBY
    require 'shaka/subcommands'
    entry = Shaka::Subcommands::TABLE.fetch(ARGV.shift)
    args = [*entry.operations.first(1), '--help']
    begin
      status = entry.run.call(args)
      exit(status.is_a?(Integer) ? status : 0)
    rescue SystemExit => e
      exit(e.status)
    end
  RUBY

  def test_requiring_subcommands_loads_no_subcommand_implementations
    assert_equal ['shaka/subcommands.rb'], loaded_after('require "shaka/subcommands"')
  end

  def test_reading_one_subcommands_operations_loads_only_that_subcommand
    loaded = loaded_after('require "shaka/subcommands"; Shaka::Subcommands::TABLE.fetch("branch").operations')

    assert_includes loaded, 'shaka/branch_head/command.rb'
    %w[shaka/doctor.rb shaka/local_review.rb shaka/seam.rb shaka/workflow.rb].each do |path|
      refute_includes loaded, path
    end
  end

  def test_each_subcommand_runs_in_isolation_without_eager_preloads
    require 'shaka/subcommands'
    Shaka::Subcommands::TABLE.each_key { |name| assert_isolated_subcommand_help(name) }
  end

  private

  def assert_isolated_subcommand_help(name)
    output, error, status = Open3.capture3(ENV_BASE, RbConfig.ruby, '--disable-gems', '-I', LIB_DIR, '-e',
                                           ISOLATED_SUBCOMMAND_PROBE, name)
    assert_predicate status, :success?, "shaka #{name} --help failed in isolation: #{error}"
    assert_includes output, "shaka #{name}", "shaka #{name} --help output unexpected"
  end
end

# Verifies that skills/shaka/scripts/shaka.rb loads only the modules needed for each command path.
class CliLazyLoadingTest < Minitest::Test
  include LazyLoadProbe

  THREAD_ID = 'PRRT_kwDOtest123'
  RESOLVE_GH = <<~RUBY.freeze
    require 'json'
    payload = if ARGV.include?('user')
                { 'login' => 'justin808' }
              elsif STDIN.read.include?('resolveReviewThread')
                { 'data' => { 'resolveReviewThread' => {
                  'thread' => { 'id' => '#{THREAD_ID}', 'isResolved' => true }
                } } }
              else
                comment = { 'author' => { 'login' => 'justin808' }, 'body' => '<!-- shaka:reply:r1 -->Fixed.' }
                thread = { 'id' => '#{THREAD_ID}', 'isResolved' => false,
                           'comments' => { 'nodes' => [{ 'author' => { 'login' => 'rev' }, 'body' => 'Fix' }, comment],
                                           'pageInfo' => { 'hasNextPage' => false, 'endCursor' => nil } } }
                { 'data' => { 'repository' => { 'pullRequest' => {
                  'reviewThreads' => { 'nodes' => [thread],
                                       'pageInfo' => { 'hasNextPage' => false, 'endCursor' => nil } }
                } } } }
              end
    print "HTTP/1.1 200 OK\\r\\n\\r\\n\#{JSON.generate(payload)}"
  RUBY

  def test_workflow_subcommand_skips_unrelated_libraries
    loaded, = loaded_by_cli('workflow', '--help')

    assert_includes loaded, 'shaka/workflow.rb'
    %w[shaka/doctor.rb shaka/github.rb shaka/local_review.rb shaka/merge.rb
       shaka/publication/publication.rb].each do |path|
      refute_includes loaded, path
    end
  end

  def test_early_dispatches_skip_unrelated_libraries
    loaded, = loaded_by_cli('repo', 'view', '--help')

    assert_includes loaded, 'shaka/repo_view.rb'
    %w[shaka/doctor.rb shaka/merge.rb shaka/publication/publication.rb shaka/workflow.rb].each do |path|
      refute_includes loaded, path
    end
  end

  def test_welcome_without_arguments_skips_unrelated_libraries
    loaded, = loaded_by_cli

    assert_includes loaded, 'shaka/welcome.rb'
    %w[shaka/doctor.rb shaka/github.rb shaka/merge.rb shaka/workflow.rb].each do |path|
      refute_includes loaded, path
    end
  end

  def test_valid_owner_repo_command_skips_subcommand_implementations
    Dir.mktmpdir('shaka-lazy-resolve') do |dir|
      FakeCommand.write(dir, 'gh', RESOLVE_GH, interpreter: '/usr/bin/env ruby')
      loaded, output = loaded_by_cli('resolve', 'owner/repo', '1', '--thread', THREAD_ID,
                                     env: { 'PATH' => FakeCommand.path(dir) })

      assert_equal({ 'thread_id' => THREAD_ID, 'is_resolved' => true }, JSON.parse(output))
      assert_includes loaded, 'shaka/github.rb'
      %w[shaka/doctor.rb shaka/local_review.rb shaka/seam.rb shaka/workflow.rb].each do |path|
        refute_includes loaded, path
      end
    end
  end

  def test_unknown_command_prints_the_full_usage_banner
    _output, error, status = Open3.capture3(ENV_BASE, *SHAKA_COMMAND, 'not-a-command')

    refute_predicate status, :success?
    assert_includes error, 'Usage: shaka (pr|comments|'
    assert_includes error, 'shaka branch check|accept|push'
    assert_includes error, 'shaka workflow'
  end

  def test_changed_tests_still_traces_lazy_subcommands_and_commands
    require_relative 'support/changed_tests'
    selector = ChangedTests.new(File.expand_path('..', __dir__))

    assert_includes selector.tests_for([%w[M skills/shaka/lib/shaka/doctor.rb]]), 'test/subcommands_test.rb'
    assert_includes selector.tests_for([%w[M skills/shaka/lib/shaka/merge_risk_gate.rb]]), 'test/cli_merge_risk_test.rb'
  end
end
