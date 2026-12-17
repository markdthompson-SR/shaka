# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'reviewer_command_fixture'
require 'shaka/review_attestation'
require 'shaka/reviewer_selection'

# OpenCode runs models from several companies, so its company comes from the model name after the route.
class OpencodeReviewerTest < Minitest::Test
  include ReviewerCommandFixture

  OPUS = { 'cli' => 'opencode', 'model' => 'anthropic/claude-opus-5-5', 'effort' => 'high' }.freeze
  GPT = { 'cli' => 'opencode', 'model' => 'github-copilot/gpt-6-sol' }.freeze

  def test_seam_check_reads_the_company_from_the_model_not_the_route
    agents = seam_agents([OPUS, GPT, { 'cli' => 'opencode', 'model' => 'openrouter/deepseek/deepseek-v4.1-flash' }])
    assert_equal([%w[anthropic opencode], %w[openai opencode], %w[deepseek opencode]],
                 agents.map { it.values_at('provider', 'model_family') })
  end

  def test_seam_check_refuses_a_model_it_cannot_attribute
    { { 'cli' => 'opencode' } => 'OpenCode needs a model',
      OPUS.merge('model' => 'anthropic/claude-opus-5-5#high') => "must not contain '#'",
      OPUS.merge('model' => 'claude-opus-5-5') => 'must be ROUTE/MODEL',
      OPUS.merge('model' => 'opencode/big-pickle') => 'claude-*, gpt-*, gemini-*, grok-*, deepseek-*',
      OPUS.merge('provider' => 'openai') => "which is anthropic's",
      OPUS.merge('model_family' => 'codex') => 'disagrees with cli opencode',
      { 'provider' => 'xai', 'model_family' => 'opencode',
        'model' => 'anthropic/claude-opus-5-5' } => "which is anthropic's" }
      .each { |entry, reason| assert_includes seam_error([entry]), reason, entry.inspect }
  end

  # A review reads settings without the schema, so an earlier-spelling entry whose provider disagrees with its
  # model must name no reviewer there either.
  def test_the_review_reader_drops_a_provider_the_model_contradicts
    conflict = { 'provider' => 'openai', 'model_family' => 'opencode', 'model' => 'anthropic/claude-opus-5-5' }
    agents = Shaka::RepositoryConfig::ReviewerEntry.normalize('local_review_agents' => [conflict])
    assert_equal [{ 'model' => 'anthropic/claude-opus-5-5' }], agents.fetch('local_review_agents')
  end

  def test_entries_that_differ_only_in_effort_are_one_reviewer
    assert_includes seam_error([OPUS, OPUS.merge('effort' => 'low')]), 'differ only in case or effort'
  end

  def test_a_value_names_the_route_and_model_and_takes_the_models_company
    reviewer = Shaka::ReviewAttestation.parse('opencode/github-copilot/claude-opus-5-5')
    assert_equal %w[opencode github-copilot/claude-opus-5-5 anthropic],
                 [reviewer.cli, reviewer.model, reviewer.provider]
    assert_equal 'opencode/github-copilot/claude-opus-5-5', reviewer.to_s
    assert_equal 'anthropic/opencode', Shaka::ReviewAttestation.family(reviewer)
    ['opencode', 'opencode/big-pickle', 'opencode/opencode/big-pickle'].each do |value|
      assert_raises(Shaka::Error, value) { Shaka::ReviewAttestation.parse(value) }
    end
  end

  def test_selection_prefers_the_entry_whose_model_another_company_made
    with_repository do |root|
      rewrite_reviewers(root, [OPUS, GPT])
      result = reviewer(root, '--implementer', 'claude/claude-opus-5-5')
      assert_equal 'different_provider', result.fetch('outcome')
      assert_equal 'opencode/github-copilot/gpt-6-sol', result.fetch('reviewer')
    end
  end

  def test_a_hint_can_prefer_a_routed_model_for_the_same_company
    with_repository do |root|
      rewrite_reviewers(root, [{ 'cli' => 'codex' }, GPT.merge('hint' => 'Ruby changes')], coverage: ['openai'])
      id = 'opencode/github-copilot/gpt-6-sol'
      result = reviewer(root, '--implementer', 'claude', '--prefer', id)
      assert_equal [id], result.fetch('reviewers')
      assert_equal 'Ruby changes', result.fetch('considered').last.fetch('hint')
      assert_empty result.dig('provider_coverage', 'gaps')
    end
  end

  def test_provider_coverage_counts_each_entry_for_its_models_company
    with_repository do |root|
      rewrite_reviewers(root, [OPUS, GPT], coverage: %w[anthropic openai])
      result = reviewer(root, '--implementer', 'claude/claude-opus-5-5')
      assert_equal %w[opencode/github-copilot/gpt-6-sol opencode/anthropic/claude-opus-5-5].sort,
                   result.fetch('reviewers').sort
      assert_empty result.dig('provider_coverage', 'gaps')
    end
  end

  private

  def seam(agents)
    with_repository do |root|
      rewrite_reviewers(root, agents)
      output, error, status = Open3.capture3(*COMMAND, 'seam', 'check', '--root', root)
      [output, error, status]
    end
  end

  def seam_agents(agents)
    output, error, status = seam(agents)
    assert_predicate status, :success?, error
    JSON.parse(output).dig('review', 'local_review_agents')
  end

  def seam_error(agents)
    _, error, status = seam(agents)
    refute_predicate status, :success?
    error
  end
end
