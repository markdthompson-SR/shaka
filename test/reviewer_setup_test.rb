# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'reviewer_command_fixture'
require 'shaka/doctor/cli_inventory'

class ReviewerSetupTest < Minitest::Test
  include ReviewerCommandFixture

  def test_skips_reviewers_this_machine_lacks_and_reports_why
    with_repository do |root|
      marker = File.join(root, 'launched')
      result = missing_setup_selection(root, marker)
      assert_equal 'same_model', result.fetch('outcome')
      assert_equal ['codex'], result.fetch('reviewers')
      assert_equal(['not set up on this machine'] * 2, result.fetch('considered').map { |row| row.fetch('reason') })
      assert_setup_notices(result)
      refute_path_exists marker
    end
  end

  def test_a_listed_reviewer_joins_once_this_machine_has_it
    with_repository do |root|
      Dir.mktmpdir do |tools|
        rewrite_reviewers(root, missing_setup_agents)
        write_reviewer_tool(tools, File.join(root, 'launched'))
        without_key = selection_with_path(root, "#{tools}:/usr/bin:/bin", '--count', '2')
        with_key = selection_with_path(root, "#{tools}:/usr/bin:/bin", '--count', '2', key: 'test-key')
        assert_equal ['claude'], without_key.fetch('reviewers')
        assert_equal %w[openrouter/deepseek/deepseek-v4.1-flash claude], with_key.fetch('reviewers')
      end
    end
  end

  def test_an_installed_configured_reviewer_needs_no_setup_notice_or_launch
    with_repository do |root|
      Dir.mktmpdir do |tools|
        marker = File.join(root, 'launched')
        rewrite_reviewers(root, [{ 'provider' => 'anthropic', 'model_family' => 'claude' }])
        write_reviewer_tool(tools, marker)
        result = selection_with_path(root, "#{tools}:/usr/bin:/bin")
        assert_equal [[], nil], result.values_at('setup_notices', 'review_blocked')
        refute_path_exists marker
      end
    end
  end

  # The agent relays setup_notices on every task, so one for a reviewer coverage never selects is noise.
  def test_coverage_leaves_uncovered_reviewers_out_of_setup_notices
    with_repository do |root|
      Dir.mktmpdir do |tools|
        rewrite_reviewers(root, missing_setup_agents, coverage: %w[anthropic])
        write_reviewer_tool(tools, File.join(root, 'launched'))
        result = selection_with_path(root, "#{tools}:/usr/bin:/bin")
        assert_equal [['claude'], []], result.values_at('reviewers', 'setup_notices')
      end
    end
  end

  def test_preferring_a_missing_model_keeps_the_configured_gap_reason
    with_repository do |root|
      entries = [{ 'cli' => 'claude' }, { 'cli' => 'codex', 'model' => 'first' },
                 { 'cli' => 'codex', 'model' => 'second', 'hint' => 'Ruby changes' }]
      rewrite_reviewers(root, entries, coverage: %w[anthropic openai])
      Dir.mktmpdir do |tools|
        write_reviewer_tool(tools, File.join(root, 'launched'))
        assert_stable_gap(root, "#{tools}:/usr/bin:/bin")
      end
    end
  end

  # A lookup that could not be checked is left to the review run to report.
  def test_keeps_a_reviewer_whose_lookup_could_not_be_checked
    entries = [{ identity: 'openai/codex', configured: true, installed: false, unchecked: true },
               { identity: 'deepseek/openrouter', configured: true, installed: false }]
    assert_equal ['deepseek/openrouter'], Shaka::Doctor::CliInventory.not_set_up(entries)
  end

  private

  def assert_stable_gap(root, path)
    args = [root, path, '--unavailable', 'codex/first']
    original = selection_with_path(*args)
    preferred = selection_with_path(*args, '--prefer', 'codex/second')
    assert_equal 'unavailable', original.dig('provider_coverage', 'gaps', 0, 'reason')
    assert_equal original.fetch('provider_coverage'), preferred.fetch('provider_coverage')
  end

  def missing_setup_selection(root, marker)
    rewrite_reviewers(root, missing_setup_agents)
    write_reviewer_tool("#{root}/tools", marker)
    selection_with_path(root, "#{root}/tools:/usr/bin:/bin")
  end

  def selection_with_path(root, path, *, key: nil)
    env = { 'SHAKA_RUBY' => RbConfig.ruby, 'PATH' => path, 'OPENROUTER_API_KEY' => key, 'HOME' => isolated_home(root) }
    output, error, status = Open3.capture3(env, *COMMAND, 'reviewer', '--root', root,
                                           '--implementer', 'codex', *)
    assert_predicate status, :success?, error
    JSON.parse(output)
  end

  def write_reviewer_tool(directory, marker)
    FileUtils.mkdir_p(directory)
    path = File.join(directory, 'claude')
    File.write(path, "#!/bin/sh\ntouch #{marker}\n")
    File.chmod(0o700, path)
  end

  def missing_setup_agents
    [{ 'provider' => 'deepseek', 'model_family' => 'openrouter',
       'model' => 'deepseek/deepseek-v4.1-flash', 'effort' => 'low' },
     { 'provider' => 'anthropic', 'model_family' => 'claude' }]
  end

  def assert_setup_notices(result)
    assert_equal 'no_reviewer_can_launch', result.fetch('review_blocked')
    notices = result.fetch('setup_notices')
    assert_equal(%w[anthropic/claude deepseek/openrouter], notices.map { |notice| notice.fetch('reviewer') }.sort)
    assert_includes notices.find { |notice| notice['reviewer'] == 'deepseek/openrouter' }.fetch('guidance'),
                    'OPENROUTER_API_KEY'
  end
end
