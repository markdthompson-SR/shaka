# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'reviewer_command_fixture'
require 'shaka/configuration/machine_reviewers'

# A throwaway repository with a machine reviewer list, and `shaka reviewer` with only named CLIs.
module ReviewerFallbackFixture
  include ReviewerCommandFixture

  CLAUDE = { 'provider' => 'anthropic', 'model_family' => 'claude' }.freeze
  CODEX = { 'provider' => 'openai', 'model_family' => 'codex' }.freeze

  private

  # The machine list must live outside the checkout under review, so HOME is its own directory.
  def with_fallback_repository(reviewers, coverage: nil, list: [{ 'cli' => 'grok', 'model' => 'grok-4.7' }])
    with_repository do |root|
      Dir.mktmpdir('shaka-fallback-home') do |home|
        @home = home
        rewrite_reviewers(root, reviewers, coverage:)
        path = File.join(home, '.agents/shaka/local-reviewers.yml')
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, YAML.dump('version' => 1, 'reviewers' => list))
        yield root
      end
    end
  end

  def isolated_home(root) = @home || super

  def remove_reviewer_list(root)
    path = File.join(root, '.agents/shaka/config.yml')
    config = YAML.safe_load_file(path)
    config['review'].delete('local_review_agents')
    File.write(path, YAML.dump(config))
  end

  # Only the named CLIs are on PATH. The path guard skips tools inside the repository.
  def select(root, clis, *, implementer: 'claude', key: nil)
    Dir.mktmpdir('shaka-fallback-clis') { |tools| select_with(root, tools, clis, [implementer, key], *) }
  end

  def select_with(root, tools, clis, (implementer, key), *)
    clis.each do |name|
      File.write(File.join(tools, name), "#!/bin/sh\nexit 1\n")
      File.chmod(0o700, File.join(tools, name))
    end
    env = { 'SHAKA_RUBY' => RbConfig.ruby, 'PATH' => "#{tools}:/usr/bin:/bin", 'OPENROUTER_API_KEY' => key,
            'HOME' => isolated_home(root) }
    output, error, status = Open3.capture3(env, *COMMAND, 'reviewer', '--root', root,
                                           '--implementer', implementer, *)
    assert_predicate status, :success?, error
    JSON.parse(output)
  end
end

# A machine reviewer list entry for a CLI the repository does not list is a fallback: it takes a
# slot only when the repository's own reviewers leave one empty.
class ReviewerFallbackTest < Minitest::Test
  include ReviewerFallbackFixture

  # Break caught: a different-provider fallback outranked a runnable same-provider repository reviewer.
  def test_a_repository_reviewer_that_can_run_is_never_replaced
    with_fallback_repository([CLAUDE]) do |root|
      result = select(root, %w[claude grok])

      assert_equal [['claude'], nil, nil], result.values_at('reviewers', 'fallbacks', 'shortfall')
    end
  end

  # The round needs one reviewer and Claude fills it, so Codex's missing CLI leaves no empty slot.
  def test_a_runnable_repository_reviewer_keeps_the_only_slot
    with_fallback_repository([CLAUDE, CODEX]) do |root|
      result = select(root, %w[claude grok])

      assert_equal [['claude'], nil, nil], result.values_at('reviewers', 'fallbacks', 'shortfall')
    end
  end

  def test_a_fallback_takes_the_slot_of_a_reviewer_whose_cli_is_missing
    with_fallback_repository([CLAUDE, CODEX]) do |root|
      result = select(root, %w[claude grok], '--count', '2')

      assert_equal %w[grok/grok-4.7 claude], result.fetch('reviewers')
      assert_equal ['grok/grok-4.7'], result.fetch('fallbacks')
      assert_includes result.fetch('note'), "From this machine's reviewer list: grok/grok-4.7."
      assert_nil result['shortfall']
    end
  end

  # A repository reviewer whose review failed frees its slot, as a missing CLI does.
  def test_a_fallback_takes_the_slot_of_a_reviewer_marked_unavailable
    with_fallback_repository([CLAUDE, CODEX]) do |root|
      result = select(root, %w[claude codex grok], '--count', '2', '--unavailable', 'codex')

      assert_equal [%w[grok/grok-4.7 claude], ['grok/grok-4.7']], result.values_at('reviewers', 'fallbacks')
    end
  end

  def test_coverage_counts_a_fallback_for_its_provider
    with_fallback_repository([CLAUDE], coverage: %w[anthropic xai]) do |root|
      result = select(root, %w[claude grok])

      assert_equal %w[claude grok/grok-4.7], result.fetch('reviewers').sort
      assert_empty result.dig('provider_coverage', 'gaps')
    end
  end

  # Break caught: a fresh host context for the implementer was labelled a machine fallback.
  def test_a_fresh_host_result_names_no_fallback
    with_fallback_repository([CLAUDE], list: [{ 'cli' => 'codex' }]) do |root|
      result = select(root, [], implementer: 'codex')

      assert_equal ['same_model', nil], result.values_at('outcome', 'fallbacks')
      assert_equal 0, result.fetch('shortfall').fetch('selected')
    end
  end

  # The summary names a covered provider no reviewer here can serve.
  def test_a_coverage_gap_summary_names_the_provider
    with_fallback_repository([CLAUDE, CODEX], coverage: %w[anthropic xai], list: []) do |root|
      result = select(root, %w[claude codex])

      assert_equal 'This machine can run 1 of the 2 local reviewers this round needs. None covers xai.',
                   result.fetch('shortfall').fetch('summary')
    end
  end

  # A fallback whose CLI is missing is skipped like a repository reviewer, and the round is short.
  def test_a_fallback_this_machine_lacks_leaves_a_shortfall_with_setup_notices
    with_fallback_repository([CLAUDE, CODEX]) do |root|
      result = select(root, %w[claude], '--count', '2')

      assert_equal ['claude'], result.fetch('reviewers')
      assert_equal({ 'needed' => 2, 'selected' => 1 }, result.fetch('shortfall').slice('needed', 'selected'))
      notices = result.fetch('setup_notices')
      assert_equal(%w[openai/codex xai/grok], notices.map { |notice| notice.fetch('reviewer') })
      assert_equal "This machine's reviewer list names xai/grok reviews, but local setup is incomplete.",
                   notices.last.fetch('summary')
    end
  end

  # Break caught: a Grok entry without a model filled a slot that its run then refused.
  def test_a_fallback_that_needs_a_model_and_names_none_is_skipped
    with_fallback_repository([CLAUDE, CODEX], list: [{ 'cli' => 'grok' }]) do |root|
      result = select(root, %w[claude grok], '--count', '2')

      assert_equal [['claude'], nil], result.values_at('reviewers', 'fallbacks')
      assert_equal 1, result.fetch('shortfall').fetch('selected')
    end
  end

  # Break caught: a model no --reviewer value can spell filled a slot the probe and run then refused.
  def test_a_fallback_whose_model_is_not_a_reviewer_name_is_skipped
    with_fallback_repository([CLAUDE, CODEX], list: [{ 'cli' => 'grok', 'model' => 'grok@4.7' }]) do |root|
      result = select(root, %w[claude grok], '--count', '2')

      assert_equal [['claude'], nil], result.values_at('reviewers', 'fallbacks')
    end
  end

  # Two runnable fallbacks compete for one empty slot: every runnable repository reviewer still runs.
  def test_extra_fallbacks_fill_only_the_empty_slot
    list = [{ 'cli' => 'grok', 'model' => 'grok-4.7' }, { 'cli' => 'codex', 'model' => 'gpt-6-astra' }]
    repository = [CLAUDE, { 'cli' => 'claude', 'model' => 'claude-opus-5-5' },
                  { 'cli' => 'codex', 'model' => 'gpt-6-sol' }]
    with_fallback_repository(repository, list:) do |root|
      result = select(root, %w[claude codex grok], '--count', '3', '--unavailable', 'codex/gpt-6-sol')
      reviewers = result.fetch('reviewers')

      assert_equal 3, reviewers.size
      assert_equal %w[claude claude/claude-opus-5-5], reviewers & %w[claude claude/claude-opus-5-5]
      assert_equal 1, result.fetch('fallbacks').size
    end
  end

  # Setup notices wait for a shortfall, so a task does not repeat them while the round is full.
  def test_a_full_round_has_no_setup_notices
    with_fallback_repository([CLAUDE, CODEX]) do |root|
      result = select(root, %w[claude])

      assert_equal [['claude'], [], nil], result.values_at('reviewers', 'setup_notices', 'shortfall')
    end
  end
end

# A fallback is only an entry selection can pick and its run will start.
class ReviewerFallbackEligibilityTest < Minitest::Test
  include ReviewerFallbackFixture

  # Break caught: an OpenRouter entry with a model its run refuses filled a slot.
  def test_a_fallback_whose_run_would_refuse_its_settings_is_skipped
    list = [{ 'cli' => 'openrouter', 'model' => 'deepseek/other' }]
    with_fallback_repository([CLAUDE, CODEX], list:) do |root|
      result = select(root, %w[claude], '--count', '2', key: 'test-key')

      assert_equal [['claude'], nil], result.values_at('reviewers', 'fallbacks')
    end
  end

  # Break caught: a key the OpenRouter adapter refuses counted as set up for a fallback.
  def test_a_fallback_whose_key_the_adapter_refuses_is_not_set_up
    list = [{ 'cli' => 'openrouter', 'model' => 'deepseek/deepseek-v4.1-flash' }]
    with_fallback_repository([CLAUDE, CODEX], list:) do |root|
      result = select(root, %w[claude], '--count', '2', key: ' test-key ')

      assert_equal [['claude'], nil], result.values_at('reviewers', 'fallbacks')
    end
  end

  # Break caught: a fallback coverage never selects hid the no-launch result and drew a setup notice.
  def test_a_fallback_outside_coverage_neither_unblocks_nor_warns
    with_fallback_repository([CODEX], coverage: %w[openai]) do |root|
      installed = select(root, %w[grok], implementer: 'claude')
      missing = select(root, [], implementer: 'claude')

      assert_equal 'no_reviewer_can_launch', installed.fetch('review_blocked')
      assert_equal(['openai/codex'], missing.fetch('setup_notices').map { |notice| notice.fetch('reviewer') })
    end
  end
end

# A reviewer is its CLI and model, so a machine entry for a listed CLI with a model the repository
# does not name is its own fallback reviewer.
class ReviewerSameCliFallbackTest < Minitest::Test
  include ReviewerFallbackFixture

  SOL = { 'cli' => 'codex', 'model' => 'gpt-6-sol' }.freeze
  ASTRA = [{ 'cli' => 'codex', 'model' => 'gpt-6-astra' }].freeze

  # The repository's Codex model failed, so another Codex model from this machine takes its slot.
  def test_another_model_of_a_listed_cli_fills_a_failed_models_slot
    with_fallback_repository([CLAUDE, SOL], list: ASTRA) do |root|
      result = select(root, %w[claude codex], '--count', '2', '--unavailable', 'codex/gpt-6-sol')

      assert_equal [%w[codex/gpt-6-astra claude], ['codex/gpt-6-astra']], result.values_at('reviewers', 'fallbacks')
    end
  end

  def test_another_model_of_a_listed_cli_covers_its_provider
    with_fallback_repository([CLAUDE, SOL], coverage: %w[anthropic openai], list: ASTRA) do |root|
      result = select(root, %w[claude codex], '--unavailable', 'codex/gpt-6-sol')

      assert_equal %w[claude codex/gpt-6-astra], result.fetch('reviewers').sort
      assert_empty result.dig('provider_coverage', 'gaps')
    end
  end

  # A machine entry with no model matches the repository's entry for its CLI, so it only fills settings.
  def test_an_entry_without_a_model_is_never_a_second_reviewer
    with_fallback_repository([CLAUDE, SOL], list: [{ 'cli' => 'codex', 'effort' => 'low' }]) do |root|
      result = select(root, %w[claude codex], '--count', '2', '--unavailable', 'codex/gpt-6-sol')

      assert_equal [['claude'], nil], result.values_at('reviewers', 'fallbacks')
    end
  end
end

# Where the machine list may come from, and when the round is not short at all.
class ReviewerFallbackBoundaryTest < Minitest::Test
  include ReviewerFallbackFixture

  MachineReviewers = Shaka::Configuration::MachineReviewers

  # Break caught: a link the checkout owns routed the lookup to a list outside it.
  def test_a_machine_list_reached_through_a_checkout_link_is_refused
    with_fallback_repository([CLAUDE]) do |root|
      FileUtils.mkdir_p(File.join(root, '.git'))
      link = File.join(root, 'linked-home')
      File.symlink(isolated_home(root), link)
      error = assert_raises(Shaka::Error) { Shaka::Configuration::MachineReviewers.load(home: link, root:) }

      assert_includes error.message, 'inside the checkout under review'
    end
  end

  # Links on the way are the machine owner's: a list that ends outside the checkout is read.
  def test_a_machine_list_reached_through_links_that_end_outside_is_read
    with_fallback_repository([CLAUDE]) do |root|
      Dir.mktmpdir('shaka-fallback-outer') do |outer|
        File.symlink(File.join(isolated_home(root), '.agents'), File.join(outer, '.agents'))

        assert_equal ['grok (model grok-4.7)'], MachineReviewers.load(home: outer, root:).labels
      end
    end
  end

  # Break caught: a machine list inside the checkout under review could choose a reviewer.
  def test_a_machine_list_inside_the_checkout_is_refused
    with_fallback_repository([CLAUDE]) do |root|
      FileUtils.mkdir_p(File.join(root, '.git'))
      home = File.join(root, 'home')
      FileUtils.mkdir_p(home)
      FileUtils.cp_r(File.join(isolated_home(root), '.agents'), home)
      error = assert_raises(Shaka::Error) { MachineReviewers.load(home:, root:) }

      assert_includes error.message, 'inside the checkout under review'
    end
  end

  # A link outside the checkout whose target is inside it resolves into the checkout.
  def test_a_machine_list_resolving_into_the_checkout_is_refused
    with_fallback_repository([CLAUDE]) do |root|
      FileUtils.mkdir_p(File.join(root, '.git'))
      Dir.mktmpdir('shaka-fallback-outer') do |outer|
        FileUtils.cp_r(isolated_home(root), File.join(root, 'inner'))
        File.symlink(File.join(root, 'inner'), File.join(outer, 'home'))
        error = assert_raises(Shaka::Error) { MachineReviewers.load(home: File.join(outer, 'home'), root:) }

        assert_includes error.message, 'inside the checkout under review'
      end
    end
  end

  # Break caught: a task's count of two went unreported when only a fresh host could review.
  def test_an_unfillable_larger_count_is_reported
    with_fallback_repository([CLAUDE], list: []) do |root|
      remove_reviewer_list(root)
      result = select(root, %w[claude], '--count', '2')

      assert_equal({ 'needed' => 2, 'selected' => 0 }, result.fetch('shortfall').slice('needed', 'selected'))
    end
  end

  # Doctor may run from a home directory that is no checkout, so the list there is read.
  def test_a_root_that_is_no_checkout_reads_the_list
    with_fallback_repository([CLAUDE]) do |root|
      home = isolated_home(root)

      assert_equal ['grok (model grok-4.7)'], MachineReviewers.load(home:, root: home).labels
    end
  end

  # Break caught: an uninstalled fallback blocked the fresh host review a repository with no list had.
  def test_an_uninstalled_fallback_does_not_block_an_empty_list
    with_fallback_repository([CLAUDE]) do |root|
      remove_reviewer_list(root)
      result = select(root, %w[claude])

      assert_equal ['same_model', nil], result.values_at('outcome', 'review_blocked')
    end
  end

  # With no repository list, a machine fallback still reviews.
  def test_with_no_repository_list_a_machine_fallback_reviews
    with_fallback_repository([CLAUDE]) do |root|
      remove_reviewer_list(root)
      result = select(root, %w[claude grok])

      assert_equal [['grok/grok-4.7'], ['grok/grok-4.7'], nil], result.values_at('reviewers', 'fallbacks', 'shortfall')
    end
  end

  # With nothing listed and no coverage, the fresh host review is the intended reviewer.
  def test_an_empty_list_reports_no_shortfall
    with_fallback_repository([CLAUDE], list: []) do |root|
      remove_reviewer_list(root)
      result = select(root, %w[claude])

      assert_equal ['same_model', nil, []], result.values_at('outcome', 'shortfall', 'setup_notices')
    end
  end
end
