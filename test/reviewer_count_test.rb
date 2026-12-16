# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'reviewer_command_fixture'
require 'shaka/reviewer_selection'
require 'shaka/seam/field_classifier'

# Running several local reviewers on one head, so every finding lands in one repair batch.
class ReviewerCountTest < Minitest::Test
  include ReviewerCommandFixture

  ROSTER = [{ 'provider' => 'anthropic', 'model_family' => 'claude' },
            { 'provider' => 'openai', 'model_family' => 'codex' },
            { 'provider' => 'xai', 'model_family' => 'grok' }].freeze

  def test_lists_the_single_reviewer_by_default
    assert_equal ['codex'], select(['claude']).fetch('reviewers')
  end

  # Claude implements; Codex and a fresh Claude both review the same head.
  def test_fills_later_slots_in_list_order_after_one_different_provider
    result = select(['claude'], count: 2)

    assert_equal 'different_provider', result.fetch('outcome')
    assert_equal %w[codex claude], result.fetch('reviewers')
  end

  def test_skips_unavailable_entries_when_filling_slots
    result = select(['claude'], unavailable: ['claude'], count: 2)

    assert_equal %w[codex grok], result.fetch('reviewers')
  end

  def test_runs_only_the_available_reviewers_when_fewer_than_requested
    result = select(['claude'], unavailable: %w[codex grok], count: 3)

    assert_equal ['claude'], result.fetch('reviewers')
  end

  def test_same_model_fallback_is_the_only_reviewer
    result = select(['codex'], reviewers: nil, count: 2)

    assert_equal 'same_model', result.fetch('outcome')
    assert_equal ['codex'], result.fetch('reviewers')
  end

  def test_requires_a_positive_count
    error = assert_raises(Shaka::Error) { select(['claude'], count: 0) }

    assert_includes error.message, 'at least 1'
  end

  def test_command_selects_several_reviewers
    with_repository do |root|
      result = reviewer(root, '--implementer', 'claude', '--count', '2')

      assert_equal(%w[codex claude], result.fetch('reviewers'))
    end
  end

  def test_command_rejects_a_count_that_is_not_an_integer
    with_repository do |root|
      _, error, status = Open3.capture3({ 'HOME' => isolated_home(root) }, *COMMAND, 'reviewer', '--root', root,
                                        '--implementer', 'claude', '--count', 'two')

      refute_predicate status, :success?
      assert_includes error, '--count'
    end
  end

  # Break caught: a maintainer's standing count was ignored unless each task passed --count.
  def test_command_reads_the_count_from_the_seam
    with_repository do |root|
      set_count(root, 2)

      assert_equal %w[codex claude],
                   reviewer(root, '--implementer', 'claude').fetch('reviewers')
      assert_equal ['codex'],
                   reviewer(root, '--implementer', 'claude', '--count', '1').fetch('reviewers')
    end
  end

  def test_the_seam_rejects_a_count_below_one
    with_repository do |root|
      set_count(root, 0)
      _, error, status = Open3.capture3({ 'HOME' => isolated_home(root) }, *COMMAND, 'reviewer', '--root', root,
                                        '--implementer', 'claude')

      refute_predicate status, :success?
      assert_includes error, 'review.local_review_count must be a whole number of at least 1'
    end
  end

  # Break caught: upgrading a seam blocked on the count as an unknown review key.
  def test_migration_retains_the_count
    data = { 'version' => 1, 'merge' => { 'preference' => 'ask' },
             'review' => { 'required' => 'none', 'local_review_count' => 2 } }
    result = Shaka::Seam::FieldClassifier.new(data).call

    assert_empty result.blocking
    assert_equal 2, result.established.dig('review', 'local_review_count')
  end

  private

  def set_count(root, count)
    path = File.join(root, '.agents/shaka/config.yml')
    settings = YAML.safe_load_file(path)
    settings['review']['local_review_count'] = count
    File.write(path, YAML.dump(settings))
  end

  def select(implementers, unavailable: [], reviewers: ROSTER, count: 1)
    Shaka::ReviewerSelection.new(
      reviewers:,
      implementers: implementers.map { |text| Shaka::ReviewAttestation.parse(text) },
      unavailable: unavailable.map { |text| Shaka::ReviewAttestation.parse(text) },
      count:
    ).call
  end
end
