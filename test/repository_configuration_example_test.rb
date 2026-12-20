# frozen_string_literal: true

require_relative 'test_helper'
require 'yaml'
require 'shaka/defaults'
require 'shaka/repository_config'
require 'shaka/local_review/runner'
require 'shaka/post_implementation/risk'
require 'shaka/seam/private_setup'
require 'shaka/stalls/command'
require_relative '../lib/instruction_tokens'

# The repository contract doubles as the browsable example of shipped defaults.
class RepositoryConfigurationExampleTest < Minitest::Test
  ROOT = File.expand_path('..', __dir__)
  POLICY_KEYS = %w[
    required ci_review_jobs local_review_agents local_review_count post_implementation replacement_prompt_file
    provider_coverage custom_instructions_file time_zone local_excluded_paths
  ].freeze

  def setup
    config = Shaka::RepositoryConfig.load(root: ROOT)
    @example = YAML.safe_load_file(File.join(ROOT, config.config_path))
    # The example stays commented so older Shaka installations can read this team's settings.
    @example.fetch('merge')['required_labels'] ||= config.merge.fetch('required_labels')
    minimal = { 'version' => 1, 'review' => { 'required' => 'none' }, 'merge' => { 'preference' => 'ask' } }
    @defaults = Shaka::RepositoryConfig.load(root: ROOT, source: YAML.dump(minimal),
                                             available_commands: config.commands.values).to_h
  end

  def test_example_includes_effective_default_sections
    @defaults.except('version', 'commands', 'paths', 'review', 'merge').each do |section, defaults|
      defaults = defaults.except('time_zone') if section == 'pr_description'
      defaults = defaults.except('model') if section == 'checkpoint'
      assert_equal defaults, example_section(section), "Update the #{section} example when defaults change"
    end
  end

  def test_example_review_defaults_match_without_changing_repository_choices
    assert_equal @defaults.fetch('review').except(*POLICY_KEYS), @example.fetch('review').except(*POLICY_KEYS)
  end

  def test_example_merge_defaults_match_without_changing_repository_choices
    policy_keys = %w[preference required_checks]
    assert_equal @defaults.fetch('merge').except(*policy_keys), @example.fetch('merge').except(*policy_keys)
  end

  def test_example_post_implementation_defaults_match
    assert_equal Shaka::Defaults.fetch('checkpoint').except('model'),
                 @example.fetch('checkpoint').except('model', 'replacement_prompt_file')
  end

  def test_private_setup_defaults_to_a_redacted_checkout_path
    setup = Shaka::Seam::PrivateSetup.new(root: ROOT, ref: nil, options: {})
    assert_equal({ 'include_checkout_path' => false }, setup.send(:wip_policy))
  end

  def test_example_matches_packaged_defaults_without_changing_repository_choices
    Shaka::Defaults.data.except('runtime').each do |section, defaults|
      defaults = defaults.except('model') if section == 'checkpoint' # This repository's choice.
      defaults.each do |key, value|
        next if POLICY_KEYS.include?(key) || key == 'preference'

        example = @example.fetch(section).fetch(key)
        example = example.except('reviewer') if key == 'opening_check' # This repository's choice.
        assert_equal value, example, "Update the #{section}.#{key} example"
      end
    end
  end

  def test_review_deadline_defaults_applied_outside_repository_config
    expected = { 'anthropic/claude' => 600, 'openai/codex' => 300, 'xai/grok' => 300,
                 'deepseek/openrouter' => 600, 'google/gemini' => 600 }
    timeouts = Shaka::Defaults.fetch('runtime', 'review_timeout_seconds')
    expected.each do |reviewer, seconds|
      options = { reviewer: }
      Shaka::LocalReviewRunner.new(options).send(:validate_timeout!)
      assert_equal seconds, options.fetch(:timeout_seconds), reviewer
      assert_equal seconds, timeouts.fetch(reviewer) { timeouts.fetch('default') }, reviewer
    end
    assert_opencode_deadline(timeouts)
  end

  # OpenCode's key starts with its model's company, so every company shares the `opencode` deadline.
  def assert_opencode_deadline(timeouts)
    options = { reviewer: 'openai/opencode' }
    Shaka::LocalReviewRunner.new(options).send(:validate_timeout!)
    assert_equal [600, 600], [options.fetch(:timeout_seconds), timeouts.fetch('opencode')]
  end

  # docs/working-with-shaka.md promises these thresholds.
  def test_stall_thresholds_applied_outside_repository_config
    options = Shaka::Stalls::Command.parse([])

    assert_equal [2, 6], options.values_at(:quiet_hours, :check_wait_hours)
    assert_equal({ 'quiet_hours' => 2, 'check_wait_hours' => 6 }, Shaka::Defaults.fetch('runtime', 'stalls'))
  end

  def test_instruction_token_defaults_applied_outside_repository_config
    expected = { 'claude' => 'claude-opus-5-5', 'codex' => 'gpt-6.1-sol', 'agy' => 'gemini-4-neon' }
    models = Shaka::Defaults.fetch('runtime', 'instruction_tokens', 'models')

    assert_equal expected, models
    assert_equal models, InstructionTokens::SETTINGS.fetch('models')
    assert_equal InstructionTokens::CLIS.keys.sort, models.keys.sort
  end

  private

  def example_section(section)
    case section
    # The opening reviewer is this repository's choice, like the code reviewers.
    when 'opening_check' then @example.fetch('pr_description').fetch(section).except('reviewer')
    when 'pr_description' then @example.fetch(section).except('opening_check', 'time_zone')
    when 'checkpoint' then @example.fetch(section).except('model')
    else @example.fetch(section)
    end
  end
end

# Shaka's own settings hold its merge and trust code from Auto, as the retired review floors did.
class RepositoryConfigurationExampleRiskAreasTest < Minitest::Test
  def test_shaka_merge_and_trust_code_counts_as_high
    areas = Shaka::RepositoryConfig.load(root: File.expand_path('..', __dir__)).high_risk_areas
    %w[skills/shaka/lib/shaka/merge_risk_gate.rb skills/shaka/lib/shaka/evidence/public_settings.rb
       skills/shaka/lib/shaka/trusted_config_source.rb
       skills/shaka/lib/shaka/repository_config/merge_schema.rb skills/shaka/config/post-implementation-risk.md
       skills/shaka/lib/shaka/post_implementation/adequacy.rb skills/shaka/lib/shaka/post_implementation_runner.rb
       skills/shaka/config/workflow.yml skills/shaka/config/defaults.yml skills/shaka/SKILL.md
       skills/shaka/scripts/shaka.rb].each do |path|
      assert_equal 'merge_and_trust', Shaka::PostImplementationRisk.hits(areas, [path]).first&.fetch('area'), path
    end
  end

  # The description's verification line is wording that no merge check reads, so the reviewer rates a change to it.
  def test_the_verification_line_renderer_is_rated_by_the_reviewer
    areas = Shaka::RepositoryConfig.load(root: File.expand_path('..', __dir__)).high_risk_areas
    publication = 'skills/shaka/lib/shaka/publication'

    assert_empty Shaka::PostImplementationRisk.hits(areas, ["#{publication}/verification_line.rb"])
    assert_equal 'merge_and_trust',
                 Shaka::PostImplementationRisk.hits(areas, ["#{publication}/feature_guard.rb"]).first&.fetch('area')
  end
end

# Areas the example shows from the packaged defaults keep the packaged patterns, so the example cannot drift.
class RepositoryConfigurationExampleAreaDriftTest < Minitest::Test
  def test_example_areas_match_the_packaged_patterns
    example = YAML.safe_load_file(File.expand_path('../.agents/shaka/config.yml', __dir__))
    %w[high_risk_areas medium_risk_areas].each do |section|
      Shaka::Defaults.fetch(section).each do |area, patterns|
        assert_equal patterns, example.fetch(section).fetch(area), "#{section}.#{area}"
      end
    end
  end
end

# Shaka's user guides and its validation and install code go to a person for a skim, as their floors did.
class RepositoryConfigurationExampleMediumAreasTest < Minitest::Test
  def test_shaka_guides_and_install_code_count_as_medium
    config = Shaka::RepositoryConfig.load(root: File.expand_path('..', __dir__))
    { 'docs/getting-started.md' => 'user_docs', 'docs/articles/one-shot-pr-study.md' => 'user_docs',
      'bin/validate' => 'validation_install', 'shaka.gemspec' => 'validation_install',
      'skills/shaka/lib/shaka/install/checkout.rb' => 'validation_install' }.each do |path, area|
      assessment = Shaka::PostImplementationRisk.assess('low', config.high_risk_areas, [path], config.medium_risk_areas)
      assert_equal [area], assessment['medium_areas_hit'].map { it['area'] }, path
    end
    reference = Shaka::PostImplementationRisk.assess('low', config.high_risk_areas, ['docs/reference/pr-record.md'],
                                                     config.medium_risk_areas)
    assert_equal 'low', reference['level']
  end
end

class RepositoryConfigRequiredLabelsTest < Minitest::Test
  def test_rejects_conflicting_and_padded_required_labels
    ['Hold', 'Awaiting-QA', 'Merge-Approved', 'Ready-for-Shaka', ' qa-approved'].each do |label|
      policy = { 'preference' => 'ask', 'required_labels' => [label] }
      error = assert_raises(Shaka::Error) { Shaka::RepositoryConfig::MergeSchema.new(policy).validate }
      assert_includes error.message, label.inspect
    end
  end

  def test_an_existing_qa_named_hold_survives_when_required_labels_are_disabled
    policy = { 'preference' => 'ask', 'hold_labels' => ['awaiting-qa'] }
    Shaka::RepositoryConfig::MergeSchema.new(policy).validate
    enabled = policy.merge('required_labels' => ['qa-approved'])

    error = assert_raises(Shaka::Error) { Shaka::RepositoryConfig::MergeSchema.new(enabled).validate }
    assert_includes error.message, 'conflicts with the required-label status awaiting-qa'
  end
end
