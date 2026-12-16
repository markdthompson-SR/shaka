# frozen_string_literal: true

require_relative 'test_helper'
require 'bundler'
require 'yaml'

class LintToolingTest < Minitest::Test
  ROOT = File.expand_path('..', __dir__)

  PROBE = <<~RUBY
    # frozen_string_literal: true
    class ProbeTest < Minitest::Test
      def test_probe
        assert [].empty?
      end
    end
  RUBY

  def test_rubocop_loads_minitest_and_performance_departments
    %w[Minitest/AssertEmpty Performance/StringReplacement].each do |cop|
      output, status = show_cops(cop)
      assert_predicate status, :success?, output
      assert_includes output, "#{cop}:\n"
    end
  end

  def test_dependabot_applies_the_organization_schedule_and_limit
    {
      'bundler' => ['/'],
      'github-actions' => ['/', '/skills/shaka/config']
    }.each do |ecosystem, directories|
      update = dependabot_update(ecosystem)

      refute_nil update, "Dependabot must include #{ecosystem}"
      assert_equal directories, Array(update['directories'] || update['directory'])
      assert_equal 'monthly', update.dig('schedule', 'interval')
      assert_equal 5, update.fetch('open-pull-requests-limit')
    end
  end

  def test_dependabot_groups_each_shipped_review_action_across_directories
    group = dependabot_update('github-actions').fetch('groups').fetch('shipped-review-actions')

    assert_equal 'dependency-name', group.fetch('group-by')
    assert_equal shipped_review_dependencies.sort, group.fetch('patterns').sort
  end

  def test_minitest_cops_inspect_files_under_test
    Dir.mktmpdir('lint-probe', File.join(ROOT, 'test')) do |directory|
      path = File.join(directory, 'probe.rb')
      File.write(path, PROBE)
      output, status = lint_file(path, 'Minitest/AssertEmpty')
      refute_predicate status, :success?, output
      assert_includes output, 'Minitest/AssertEmpty'
    end
  end

  private

  def dependabot_update(ecosystem)
    updates = YAML.safe_load_file(File.join(ROOT, '.github', 'dependabot.yml')).fetch('updates')
    updates.find { |entry| entry['package-ecosystem'] == ecosystem }
  end

  def shipped_review_dependencies
    workflow = YAML.safe_load_file(File.join(ROOT, 'skills/shaka/config/claude-code-review.yml'))
    steps = workflow.fetch('jobs').fetch('claude-review').fetch('steps')
    steps.filter_map { |step| step['uses']&.split('@', 2)&.first }
  end

  def show_cops(cop)
    Bundler.with_unbundled_env do
      Open3.capture2e(
        { 'BUNDLE_GEMFILE' => File.join(ROOT, 'Gemfile') },
        'bundle', 'exec', 'rubocop', '--show-cops', cop,
        chdir: ROOT
      )
    end
  end

  def lint_file(path, cop)
    Bundler.with_unbundled_env do
      Open3.capture2e(
        { 'BUNDLE_GEMFILE' => File.join(ROOT, 'Gemfile') },
        'bundle', 'exec', 'rubocop', '--only', cop, path,
        chdir: ROOT
      )
    end
  end
end
