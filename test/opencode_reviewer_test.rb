# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'reviewer_command_fixture'
require 'shaka/review_attestation'
require 'shaka/reviewer_selection'

# OpenCode runs models from several companies, so its provider comes from the model name after the last `/`,
# falling back to `opencode` when the prefix is unrecognized.
module OpencodeReviewerFixture
  include ReviewerCommandFixture

  OPUS = { 'cli' => 'opencode', 'model' => 'anthropic/claude-opus-5-5', 'effort' => 'high' }.freeze
  GPT = { 'cli' => 'opencode', 'model' => 'github-copilot/gpt-6-sol' }.freeze
  MUSE = { 'cli' => 'opencode', 'model' => 'opencode-go/muse-spark-1.3-contributor' }.freeze
  PICKLE = { 'cli' => 'opencode', 'model' => 'opencode/big-pickle' }.freeze
  BEAM = { 'cli' => 'opencode', 'model' => 'opencode-go/beam-contributor' }.freeze
end

class OpencodeReviewerTest < Minitest::Test
  include OpencodeReviewerFixture

  REFUSED = {
    { 'cli' => 'opencode' } => 'OpenCode needs a model',
    OPUS.merge('model' => 'anthropic/claude-opus-5-5#high') => "must not contain '#'",
    OPUS.merge('model' => 'claude-opus-5-5') => 'must be ROUTE/MODEL',
    OPUS.merge('model' => '/') => 'must be ROUTE/MODEL',
    OPUS.merge('model' => 'anthropic/') => 'must be ROUTE/MODEL',
    OPUS.merge('model' => '/big-pickle') => 'must be ROUTE/MODEL',
    OPUS.merge('model' => 'a//b') => 'must be ROUTE/MODEL',
    OPUS.merge('model' => 'anthropic/ ') => 'must be ROUTE/MODEL',
    OPUS.merge('provider' => 'openai') => "which is anthropic's",
    MUSE.merge('provider' => 'openai') => "which is meta's",
    PICKLE.merge('provider' => 'anthropic') => 'which uses fallback provider opencode',
    OPUS.merge('model_family' => 'codex') => 'disagrees with cli opencode',
    { 'provider' => 'xai', 'model_family' => 'opencode',
      'model' => 'anthropic/claude-opus-5-5' } => "which is anthropic's",
    { 'provider' => 'anthropic', 'model_family' => 'opencode',
      'model' => 'opencode/big-pickle' } => 'which uses fallback provider opencode'
  }.freeze

  PARSED = {
    'opencode/github-copilot/claude-opus-5-5' => %w[github-copilot/claude-opus-5-5 anthropic],
    'opencode/opencode-go/muse-spark-1.3-contributor' => %w[opencode-go/muse-spark-1.3-contributor meta],
    'opencode/opencode/big-pickle' => %w[opencode/big-pickle opencode]
  }.freeze

  INVALID_VALUES = ['opencode', 'opencode/big-pickle', 'opencode/', 'opencode//big-pickle',
                    'opencode/anthropic/', 'opencode/a//b'].freeze

  def test_seam_check_reads_the_company_from_the_model_not_the_route
    agents = seam_agents([OPUS, GPT, { 'cli' => 'opencode', 'model' => 'openrouter/deepseek/deepseek-v4.1-flash' },
                          MUSE, PICKLE, { 'provider' => 'opencode', 'model_family' => 'opencode',
                                          'model' => 'opencode-go/beam-contributor' }])
    assert_equal([%w[anthropic opencode], %w[openai opencode], %w[deepseek opencode],
                  %w[meta opencode], %w[opencode opencode], %w[opencode opencode]],
                 agents.map { it.values_at('provider', 'model_family') })
  end

  def test_seam_check_refuses_malformed_models_and_conflicting_providers
    REFUSED.each { |entry, reason| assert_includes seam_error([entry]), reason, entry.inspect }
  end

  # A review reads settings without the schema, so an earlier-spelling entry whose provider disagrees with its
  # model must name no reviewer there either.
  def test_the_review_reader_drops_a_provider_the_model_contradicts
    conflicts = [
      { 'provider' => 'openai', 'model_family' => 'opencode', 'model' => 'anthropic/claude-opus-5-5' },
      { 'provider' => 'anthropic', 'model_family' => 'opencode', 'model' => 'opencode/big-pickle' }
    ]
    agents = Shaka::RepositoryConfig::ReviewerEntry.normalize('local_review_agents' => conflicts)
    assert_equal [{ 'model' => 'anthropic/claude-opus-5-5' }, { 'model' => 'opencode/big-pickle' }],
                 agents.fetch('local_review_agents')
  end

  def test_entries_that_differ_only_in_effort_are_one_reviewer
    assert_includes seam_error([OPUS, OPUS.merge('effort' => 'low')]), 'differ only in case or effort'
  end

  def test_a_value_names_the_route_and_model_and_takes_the_models_company
    PARSED.each do |value, (model, provider)|
      reviewer = Shaka::ReviewAttestation.parse(value)
      assert_equal ['opencode', model, provider], [reviewer.cli, reviewer.model, reviewer.provider]
      assert_equal value, reviewer.to_s
      assert_equal "#{provider}/opencode", Shaka::ReviewAttestation.family(reviewer)
    end
    INVALID_VALUES.each { |value| assert_raises(Shaka::Error, value) { Shaka::ReviewAttestation.parse(value) } }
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

class OpencodeReviewerSelectionTest < Minitest::Test
  include OpencodeReviewerFixture

  def test_selection_prefers_the_entry_whose_model_another_company_made
    with_repository do |root|
      rewrite_reviewers(root, [OPUS, GPT])
      result = reviewer(root, '--implementer', 'claude/claude-opus-5-5')
      assert_equal %w[different_provider opencode/github-copilot/gpt-6-sol], result.values_at('outcome', 'reviewer')
    end
  end

  def test_selection_handles_muse_and_unrecognized_opencode_providers
    with_repository do |root|
      assert_selection(root, [OPUS, PICKLE], 'claude/claude-opus-5-5', 'different_provider',
                       'opencode/opencode/big-pickle')
      assert_selection(root, [PICKLE], 'opencode/opencode-go/beam-contributor', 'same_provider',
                       'opencode/opencode/big-pickle')
      assert_selection(root, [MUSE, BEAM], 'opencode/opencode-go/muse-ember-1.1-free', 'different_provider',
                       'opencode/opencode-go/beam-contributor')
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
      assert_coverage(root, [OPUS, GPT], %w[anthropic openai],
                      %w[opencode/anthropic/claude-opus-5-5 opencode/github-copilot/gpt-6-sol], [])
      assert_coverage(root, [OPUS, PICKLE], %w[anthropic openai],
                      %w[opencode/anthropic/claude-opus-5-5], %w[openai])
      assert_coverage(root, [MUSE, PICKLE], %w[meta opencode],
                      %w[opencode/opencode-go/muse-spark-1.3-contributor opencode/opencode/big-pickle], [])
    end
  end

  private

  def assert_selection(root, agents, implementer, outcome, chosen)
    rewrite_reviewers(root, agents)
    result = reviewer(root, '--implementer', implementer)
    assert_equal [outcome, chosen], result.values_at('outcome', 'reviewer')
  end

  def assert_coverage(root, agents, coverage, expected_reviewers, expected_gaps)
    rewrite_reviewers(root, agents, coverage:)
    result = reviewer(root, '--implementer', 'claude/claude-opus-5-5')
    assert_equal expected_reviewers.sort, result.fetch('reviewers').sort
    gaps = result.dig('provider_coverage', 'gaps').map { it.fetch('provider') }
    assert_equal expected_gaps, gaps
  end
end
