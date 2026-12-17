# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'reviewer_command_fixture'
require 'shaka/reviewer_selection'
require 'shaka/review_coverage'
require 'shaka/repository_config'
require 'shaka/seam/field_classifier'

# Composes coverage with selection the way `shaka reviewer` does; not_set_up lists PROVIDER/FAMILY names.
module ProviderCoverageSelection
  CLAUDE = { 'provider' => 'anthropic', 'model_family' => 'claude' }.freeze
  CODEX = { 'provider' => 'openai', 'model_family' => 'codex' }.freeze
  PAIR = [CLAUDE, CODEX].freeze
  BOTH = %w[anthropic openai].freeze

  private

  def choose(implementers, coverage: BOTH, reviewers: PAIR, unavailable: [], not_set_up: [])
    blocked = identities(unavailable)
    Shaka::ReviewerSelection.new(
      reviewers: Shaka::ReviewCoverage.candidates(reviewers, coverage), implementers: identities(implementers),
      unavailable: blocked, not_set_up:, count: Shaka::ReviewCoverage.count('provider_coverage' => coverage)
    ).call(coverage: coverage.any?)
  end

  def identities(list) = list.map { |text| Shaka::ReviewAttestation.parse(text) }
end

# review.provider_coverage runs one local reviewer per listed provider in place of
# review.local_review_count, and names each listed provider that could not review as a gap.
class ReviewProviderCoverageTest < Minitest::Test
  include ReviewerCommandFixture
  include ProviderCoverageSelection

  GROK = { 'provider' => 'xai', 'model_family' => 'grok' }.freeze

  def test_without_coverage_the_count_chooses_and_nothing_is_a_gap
    result = choose(['claude'], coverage: [])

    assert_equal ['codex'], result.fetch('reviewers')
    assert_empty gaps(result, [])
  end

  # A different provider still goes first; the rest follow the reviewer list.
  def test_runs_one_reviewer_per_listed_provider
    assert_equal %w[codex claude], choose(['claude']).fetch('reviewers')
    assert_equal %w[claude codex], choose(['codex']).fetch('reviewers')
    assert_empty gaps(choose(['codex']))
  end

  def test_a_listed_reviewer_outside_coverage_does_not_run
    result = choose(['claude'], coverage: ['anthropic'], reviewers: [GROK, CLAUDE])

    assert_equal ['claude'], result.fetch('reviewers')
  end

  def test_an_unusable_entry_gives_way_to_the_next_from_its_provider
    other = CODEX.merge('model' => 'gpt-6-sol')
    result = choose(['claude'], reviewers: [CODEX, other, CLAUDE], unavailable: ['codex'])

    assert_equal %w[codex/gpt-6-sol claude], result.fetch('reviewers')
  end

  # Writing a change is not reviewing it, so the implementing provider can still be a gap.
  def test_a_missing_cli_and_an_unavailable_reviewer_name_their_reason
    not_set_up = choose(['codex'], not_set_up: ['openai/codex'])
    unavailable = choose(['codex'], unavailable: ['codex'])

    assert_equal ['claude'], not_set_up.fetch('reviewers')
    assert_equal [gap('openai', Shaka::ReviewCoverage::NOT_SET_UP)], gaps(not_set_up)
    assert_equal [gap('openai', Shaka::ReviewCoverage::UNAVAILABLE)], gaps(unavailable)
  end

  def test_a_blocked_sibling_does_not_hide_the_first_missing_cli
    result = choose(['claude'], reviewers: [CLAUDE, CODEX, CODEX.merge('model' => 'other')],
                                not_set_up: ['openai/codex'], unavailable: ['codex/other'])

    assert_equal [gap('openai', Shaka::ReviewCoverage::NOT_SET_UP)], gaps(result)
  end

  def test_an_unlisted_provider_is_a_gap
    result = choose(['claude'], reviewers: [CLAUDE])

    assert_equal [gap('openai', Shaka::ReviewCoverage::NOT_LISTED)], gaps(result)
  end

  def test_provider_names_fold_case
    coverage = %w[Anthropic OPENAI]

    assert_empty gaps(choose(['claude'], coverage:), coverage)
  end

  def test_the_command_runs_both_providers_and_refuses_a_task_count
    with_repository do |root|
      set_review(root, 'provider_coverage' => BOTH)
      result = reviewer(root, '--implementer', 'claude')
      _, error, status = Open3.capture3({ 'HOME' => isolated_home(root) }, *COMMAND, 'reviewer', '--root', root,
                                        '--implementer', 'claude', '--count', '1')

      assert_equal %w[codex claude], result.fetch('reviewers')
      assert_empty result.fetch('provider_coverage').fetch('gaps')
      refute_predicate status, :success?
      assert_includes error, '--count does not apply'
    end
  end

  def test_the_seam_rejects_malformed_coverage
    [['openai/codex'], 'openai', %w[openai OpenAI], [' openai']].each do |value|
      error = assert_raises(Shaka::Error, value.inspect) { validate('provider_coverage' => value) }

      assert_includes error.message, 'review.provider_coverage'
    end
  end

  def test_the_seam_rejects_coverage_with_a_count
    error = assert_raises(Shaka::Error) { validate('provider_coverage' => BOTH, 'local_review_count' => 2) }

    assert_includes error.message, 'remove review.local_review_count'
    validate('provider_coverage' => [], 'local_review_count' => 2)
  end

  def test_the_command_refuses_a_seam_with_malformed_coverage
    with_repository do |root|
      set_review(root, 'provider_coverage' => ['openai/codex'])
      _, error, status = Open3.capture3({ 'HOME' => isolated_home(root) }, *COMMAND, 'reviewer', '--root', root,
                                        '--implementer', 'claude')

      refute_predicate status, :success?
      assert_includes error, 'review.provider_coverage must be a list of provider names'
    end
  end

  def test_migration_retains_coverage
    data = { 'version' => 1, 'merge' => { 'preference' => 'ask' },
             'review' => { 'required' => 'none', 'provider_coverage' => BOTH } }
    result = Shaka::Seam::FieldClassifier.new(data).call

    assert_empty result.blocking
    assert_equal BOTH, result.established.dig('review', 'provider_coverage')
  end

  private

  def gap(provider, reason) = { 'provider' => provider, 'reason' => reason }

  def validate(review) = Shaka::ReviewCoverage.validate!(review)

  def set_review(root, values)
    path = File.join(root, '.agents/shaka/config.yml')
    settings = YAML.safe_load_file(path)
    settings['review'].merge!(values)
    File.write(path, YAML.dump(settings))
  end

  def gaps(selection, coverage = BOTH) = Shaka::ReviewCoverage.coverage(coverage, selection).fetch('gaps')
end
