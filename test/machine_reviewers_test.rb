# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'doctor_helper'
require_relative 'repository_fixture'
require 'shaka/configuration/machine_reviewers'

# Builds a home directory holding ~/.agents/shaka/local-reviewers.yml.
module MachineReviewersFixture
  def with_home(reviewers, version: 1)
    Dir.mktmpdir('shaka-home') do |home|
      text = reviewers.is_a?(String) ? reviewers : YAML.dump('version' => version, 'reviewers' => reviewers)
      write_list(home, text) if reviewers
      yield home
    end
  end

  def write_list(home, text)
    path = File.join(home, '.agents/shaka/local-reviewers.yml')
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
  end

  # Code that reads the list through Dir.home sees this home directory.
  def with_env_home(home)
    original = Dir.home
    ENV['HOME'] = home
    yield
  ensure
    ENV['HOME'] = original
  end

  def claude(settings = {}) = { 'provider' => 'anthropic', 'model_family' => 'claude' }.merge(settings)
  def codex(settings = {}) = { 'provider' => 'openai', 'model_family' => 'codex' }.merge(settings)
  def grok = { 'provider' => 'xai', 'model_family' => 'grok', 'model' => 'grok-4.7' }
  def deepseek = { 'provider' => 'deepseek', 'model_family' => 'openrouter', 'model' => 'deepseek/deepseek-v4.1-flash' }
end

class MachineReviewersTest < Minitest::Test
  include MachineReviewersFixture

  Machine = Shaka::Configuration::MachineReviewers

  def test_an_absent_file_lists_nothing
    with_home(nil) { |home| assert_nil Machine.load(home:) }
    assert_nil Machine.load(home: nil)
  end

  # Both spellings the repository accepts name the same reviewer.
  def test_matches_by_cli_or_by_provider_and_model_family
    with_home([{ 'cli' => 'claude', 'effort' => 'high' }, codex('effort' => 'low')]) do |home|
      machine = Machine.load(home:)

      assert_equal({ 'effort' => 'high' }, machine.fill(claude))
      assert_equal({ 'effort' => 'low' }, machine.fill(codex))
      assert_empty machine.fill(grok)
      assert_equal %w[claude codex], machine.labels
    end
  end

  # The repository's value wins; the machine fills only what it leaves unset.
  def test_fills_only_values_the_repository_entry_leaves_unset
    with_home([{ 'cli' => 'claude', 'model' => 'claude-opus-5-5', 'effort' => 'high' }]) do |home|
      machine = Machine.load(home:)

      assert_equal({ 'model' => 'claude-opus-5-5', 'effort' => 'high' }, machine.fill(claude))
      assert_equal({ 'effort' => 'high' }, machine.fill(claude('model' => 'Claude-Opus-5-5')))
      assert_empty machine.fill(nil)
    end
  end

  # Break caught: a machine entry for one model lent its effort to a repository entry for another.
  def test_an_entry_for_another_model_does_not_match
    with_home([{ 'cli' => 'claude', 'model' => 'claude-opus-5-5', 'effort' => 'high' }]) do |home|
      machine = Machine.load(home:)

      assert_nil machine.match(claude('model' => 'claude-sonnet-5-5'))
      assert_empty machine.fill(claude('model' => 'claude-sonnet-5-5'))
      assert_equal(%w[claude-opus-5-5], machine.fallbacks([claude('model' => 'claude-sonnet-5-5')]).map { it['model'] })
    end
  end

  def test_the_first_matching_entry_fills
    list = [{ 'cli' => 'codex', 'model' => 'gpt-6-astra', 'effort' => 'high' }, { 'cli' => 'codex', 'effort' => 'low' }]
    with_home(list) do |home|
      machine = Machine.load(home:)

      assert_equal({ 'model' => 'gpt-6-astra', 'effort' => 'high' }, machine.fill(codex))
      assert_equal({ 'effort' => 'low' }, machine.fill(codex('model' => 'gpt-6-sol')))
      assert_empty machine.fallbacks([codex('model' => 'gpt-6-astra')])
      assert_equal(%w[gpt-6-astra], machine.fallbacks([codex('model' => 'gpt-6-sol')]).map { |entry| entry['model'] })
    end
  end

  def test_refuses_a_malformed_file_and_names_it
    {
      [claude, { 'cli' => 'claude' }] => 'more than once',
      [claude('model' => 'claude-opus-5-5'), { 'cli' => 'claude', 'model' => 'Claude-Opus-5-5' }] => 'more than once',
      [{ 'cli' => 'gemini' }] => 'cli must be one of',
      [{ 'cli' => 'claude', 'provider' => 'openai' }] => 'disagrees with cli claude',
      [{ 'model' => 'claude-opus-5-5' }] => 'missing',
      [claude('effort' => 3)] => 'effort must be a level name',
      [claude('prompt' => 'x')] => 'unknown key prompt',
      "reviewers: [\n" => 'not valid YAML'
    }.each { |reviewers, message| assert_malformed(reviewers, message) }
  end

  def test_refuses_malformed_or_conflicting_opencode_entries
    {
      [{ 'cli' => 'opencode', 'model' => 'anthropic/' }] => 'must be ROUTE/MODEL',
      [{ 'cli' => 'opencode', 'model' => '/big-pickle' }] => 'must be ROUTE/MODEL',
      [{ 'cli' => 'opencode', 'model' => 'opencode/big-pickle', 'provider' => 'anthropic' }] =>
        'uses fallback provider opencode'
    }.each { |reviewers, message| assert_malformed(reviewers, message) }
  end

  def test_refuses_another_version
    assert_malformed([claude], 'version', version: 2)
  end

  private

  def assert_malformed(reviewers, message, version: 1)
    with_home(reviewers, version:) do |home|
      error = assert_raises(Shaka::Error) { Machine.load(home:) }
      assert_includes error.message, message
      assert_includes error.message, '.agents/shaka/local-reviewers.yml'
    end
  end
end

# Which entries are fallbacks, and the values each supplies.
class MachineReviewersFallbackTest < Minitest::Test
  include MachineReviewersFixture

  Machine = Shaka::Configuration::MachineReviewers

  FALLBACK_LIST = [{ 'cli' => 'claude', 'model' => 'claude-opus-5-5' }, { 'cli' => 'grok', 'effort' => 'low' },
                   { 'cli' => 'grok', 'model' => 'grok-4.7' }, { 'cli' => 'grok', 'model' => 'grok-4.6' }].freeze

  def named(value) = Shaka::ReviewAttestation.parse(value)

  # Every entry no repository entry matches is its own reviewer, including another model of a
  # listed CLI.
  def test_each_unmatched_entry_that_can_start_is_a_fallback
    with_home(FALLBACK_LIST) do |home|
      fallbacks = Machine.load(home:).fallbacks([claude('model' => 'claude-sonnet-5-5'), codex])

      assert_equal(%w[claude-opus-5-5 grok-4.7 grok-4.6], fallbacks.map { it['model'] })
    end
  end

  def test_a_fallback_supplies_its_own_values
    with_home(FALLBACK_LIST) do |home|
      machine = Machine.load(home:)

      assert_equal({ 'model' => 'grok-4.6' }, machine.values_for([claude, codex], named('Grok/grok-4.6')))
      assert_equal({ 'model' => 'claude-opus-5-5' },
                   machine.values_for([claude('model' => 'claude-sonnet-5-5')], named('claude/claude-opus-5-5')))
    end
  end

  def test_a_fallback_must_be_covered
    with_home(FALLBACK_LIST) do |home|
      machine = Machine.load(home:)

      assert_equal(%w[claude-opus-5-5], machine.fallbacks([codex], covered: %w[anthropic openai]).map { it['model'] })
      assert_empty machine.values_for([codex], named('grok/grok-4.7'), covered: %w[anthropic])
    end
  end

  def test_a_fallback_must_be_able_to_start_and_a_check_takes_none_of_its_values
    with_home(FALLBACK_LIST) do |home|
      machine = Machine.load(home:)

      assert_empty machine.values_for([codex], named('grok/grok-4.7'), fallback: false)
      assert_equal ['--model is required for xai/grok', nil, nil], machine.fallback_review([claude, codex]).map(&:last)
    end
  end

  OPENCODE_FALLBACKS = [{ 'cli' => 'opencode', 'model' => 'openai/gpt-6-sol' },
                        { 'cli' => 'opencode', 'model' => 'opencode-go/muse-spark-1.3-contributor' },
                        { 'cli' => 'opencode', 'model' => 'opencode/big-pickle' }].freeze

  # OpenCode names its provider from the model (falling back to `opencode`), so coverage filters fallbacks by it.
  def test_an_opencode_entry_is_a_fallback_for_its_models_company
    with_home(OPENCODE_FALLBACKS) do |home|
      machine = Machine.load(home:)
      pairs = ->(covered) { machine.fallbacks([claude], covered:).map { it.values_at('provider', 'model_family') } }
      assert_equal([%w[openai opencode]], pairs.call(%w[anthropic openai]))
      assert_equal([%w[meta opencode], %w[opencode opencode]], pairs.call(%w[meta opencode]))
    end
  end

  # Break caught: an identity with no adapter became a fallback and blocked the launch.
  def test_an_entry_shaka_cannot_launch_is_not_a_fallback
    with_home([{ 'provider' => 'acme', 'model_family' => 'widget' }]) do |home|
      reasons = Machine.load(home:).fallback_review([]).map(&:last)

      assert_equal ['Shaka has no adapter for its CLI'], reasons
    end
  end

  # Break caught: a scalar provider_coverage, which only seam check rejects, crashed a review run.
  def test_coverage_reads_a_malformed_value_without_raising
    assert_equal %w[openai], Machine.covered('provider_coverage' => 'OpenAI')
    assert_equal %w[openai], Machine.covered('provider_coverage' => ['openai', 3])
    assert_empty Machine.covered(nil)
  end

  # Break caught: the probe borrowed effort from an earlier entry that selection skipped.
  def test_settings_come_from_the_entry_selection_uses
    list = [{ 'cli' => 'openrouter', 'effort' => 'medium' }, deepseek]
    with_home(list) do |home|
      reviewer = Shaka::ReviewAttestation.parse('openrouter/deepseek/deepseek-v4.1-flash')
      assert_equal({ 'model' => 'deepseek/deepseek-v4.1-flash' }, Machine.load(home:).values_for([claude], reviewer))
    end
  end
end

class MachineReviewersDoctorTest < Minitest::Test
  include MachineReviewersFixture
  include DoctorHelper
  include RepositoryConfigTestHelpers

  # Doctor gives full setup suggestions every run; the list no longer narrows them.
  def test_doctor_suggests_setup_for_every_missing_configured_reviewer
    review = review_policy('local_review_agents' => [claude, codex, deepseek])
    with_repository('review' => review) do |root|
      with_home([claude, codex]) do |home|
        report, = doctor(root:, environment: { 'HOME' => home })

        assert_includes report, '[DEGRADED] Reviewer CLIs'
        assert_includes report, 'Machine reviewers: claude, codex available on this machine'
        assert_includes report, 'This repository configures deepseek/openrouter reviews, but local setup is incomplete.'
      end
    end
  end

  # A reviewer coverage leaves out stays optional whether or not the machine lists it.
  def test_listing_an_uncovered_reviewer_adds_no_warning
    review = review_policy('provider_coverage' => %w[anthropic openai], 'local_review_agents' => [claude, codex, grok])
    with_repository('review' => review) do |root|
      with_home([grok]) do |home|
        report, = doctor(root:, environment: { 'HOME' => home }, executable: ->(name, *) { name != 'grok' })

        assert_includes report, '[HEALTHY] Reviewer CLIs'
        refute_includes report, 'This repository configures xai/grok reviews'
      end
    end
  end

  # The machine list may name either of one CLI's two models; the missing CLI still warns.
  def test_a_machine_entry_for_one_of_two_models_keeps_its_cli_warning
    sonnet = claude('model' => 'claude-sonnet-5-5')
    review = review_policy('local_review_agents' => [sonnet, claude('model' => 'claude-opus-5-5'), codex])
    with_repository('review' => review) do |root|
      with_home([sonnet]) do |home|
        report, = doctor(root:, environment: { 'HOME' => home }, executable: ->(name, *) { name != 'claude' })

        assert_includes report, 'This repository configures anthropic/claude reviews, but local setup is incomplete.'
      end
    end
  end

  # The file cannot quiet a covered provider.
  def test_a_covered_reviewer_warns_even_when_unlisted
    review = review_policy('provider_coverage' => %w[anthropic openai], 'local_review_agents' => [claude, codex])
    with_repository('review' => review) do |root|
      with_home([claude]) do |home|
        report, = doctor(root:, environment: { 'HOME' => home }, executable: ->(name, *) { name != 'codex' })

        assert_includes report, 'This repository configures openai/codex reviews, but local setup is incomplete.'
      end
    end
  end

  def test_a_malformed_file_degrades_and_names_the_path
    review = review_policy('local_review_agents' => [claude, codex])
    with_repository('review' => review) do |root|
      with_home([claude, claude]) do |home|
        report, = doctor(root:, environment: { 'HOME' => home })

        assert_includes report, '[DEGRADED] Reviewer CLIs'
        assert_includes report, "#{home}/.agents/shaka/local-reviewers.yml"
      end
    end
  end
end

# Doctor names each machine entry's role in this repository.
class MachineReviewersDoctorFallbackTest < Minitest::Test
  include MachineReviewersFixture
  include DoctorHelper
  include RepositoryConfigTestHelpers

  # An entry for a CLI the repository does not list is a fallback here.
  def test_an_entry_for_an_unlisted_cli_is_a_fallback
    review = review_policy('local_review_agents' => [claude, codex])
    with_repository('review' => review) do |root|
      with_home([claude, codex, grok]) do |home|
        report, = doctor(root:, environment: { 'HOME' => home })

        assert_includes report, '[HEALTHY] Reviewer CLIs'
        assert_includes report, "xai/grok: grok on PATH (fallback from this machine's reviewer list)."
        assert_includes report, 'grok (model grok-4.7) is a fallback: it reviews when a repository reviewer cannot.'
      end
    end
  end

  # Doctor counts each model as a reviewer, as selection does, so a second model fills a count of two.
  def test_doctor_counts_a_fallback_model_toward_the_reviewer_count
    review = review_policy('local_review_count' => 2, 'local_review_agents' => [codex('model' => 'gpt-6-sol')])
    with_repository('review' => review) do |root|
      with_home([codex('model' => 'gpt-6-astra')]) do |home|
        report, = doctor(root:, environment: { 'HOME' => home }, executable: ->(name, *) { name == 'codex' })

        refute_includes report, 'reviewers requested'
      end
    end
  end

  # A reviewer is its CLI and model, so an entry for a listed CLI with another model is a fallback.
  def test_an_entry_for_another_model_of_a_listed_cli_is_a_fallback
    review = review_policy('local_review_agents' => [{ 'cli' => 'claude', 'model' => 'claude-sonnet-5-5' },
                                                     codex, grok])
    with_repository('review' => review) do |root|
      with_home([{ 'cli' => 'claude', 'model' => 'claude-opus-5-5' }, { 'cli' => 'grok' }]) do |home|
        report, = doctor(root:, environment: { 'HOME' => home }, executable: ->(name, *) { name == 'codex' })

        assert_includes report, 'This repository configures anthropic/claude reviews, but local setup is incomplete.'
        assert_includes report,
                        'claude (model claude-opus-5-5) is a fallback: it reviews when a repository reviewer cannot.'
      end
    end
  end

  def test_doctor_says_why_an_entry_is_not_a_fallback
    review = review_policy('local_review_agents' => [claude, codex])
    with_repository('review' => review) do |root|
      with_home([{ 'cli' => 'grok' }]) do |home|
        report, = doctor(root:, environment: { 'HOME' => home })

        assert_includes report, 'grok is not a fallback here: --model is required for xai/grok.'
      end
    end
  end

  # Break caught: a fallback coverage never selects drew a setup warning.
  def test_doctor_gives_no_setup_warning_for_a_fallback_outside_coverage
    review = review_policy('provider_coverage' => %w[anthropic openai], 'local_review_agents' => [claude, codex])
    with_repository('review' => review) do |root|
      with_home([grok]) do |home|
        report, = doctor(root:, environment: { 'HOME' => home }, executable: ->(name, *) { name != 'grok' })

        assert_includes report, '[HEALTHY] Reviewer CLIs'
        assert_includes report, 'grok (model grok-4.7) is not a fallback here: provider_coverage does not name xai.'
      end
    end
  end

  # Doctor counts a fallback toward coverage, as selection does.
  def test_a_fallback_covers_a_provider_in_doctor
    review = review_policy('provider_coverage' => %w[anthropic xai], 'local_review_agents' => [claude])
    with_repository('review' => review) do |root|
      with_home([grok]) do |home|
        report, = doctor(root:, environment: { 'HOME' => home })

        refute_includes report, 'covered provider xai'
      end
    end
  end

  # Break caught: a missing fallback in a repository with no reviewer list printed a count shortfall
  # beside "fresh host review remains available".
  def test_a_missing_fallback_without_repository_reviewers_omits_count_shortfall
    review = review_policy.except('local_review_agents')
    with_repository('review' => review) do |root|
      with_home([grok]) do |home|
        report, = doctor(root:, environment: { 'HOME' => home }, executable: ->(name, *) { name != 'grok' })

        assert_includes report, '[DEGRADED] Reviewer CLIs'
        assert_includes report, 'No local reviewers configured; fresh host review remains available.'
        assert_includes report, "This machine's reviewer list names xai/grok reviews, but local setup is incomplete."
        refute_includes report, 'reviewers requested'
      end
    end
  end

  # Fresh host review covers one review, so a requested count of two still reports the shortfall.
  def test_a_missing_fallback_without_repository_reviewers_keeps_a_larger_count_shortfall
    review = review_policy('local_review_count' => 2).except('local_review_agents')
    with_repository('review' => review) do |root|
      with_home([grok]) do |home|
        report, = doctor(root:, environment: { 'HOME' => home }, executable: ->(name, *) { name != 'grok' })

        assert_includes report, '0 reviewers available; 2 reviewers requested.'
        assert_includes report, "This machine's reviewer list names xai/grok reviews, but local setup is incomplete."
      end
    end
  end
end

require_relative 'review_agent_settings_test'

class MachineReviewersRunTest < Minitest::Test
  include MachineReviewersFixture
  include ReviewAgentSettingsFixture

  def test_machine_model_and_effort_fill_what_the_repository_leaves_unset
    with_repository(codex_agent('effort' => 'medium')) do |*checkout|
      with_home([codex('model' => 'gpt-6-astra', 'effort' => 'high')]) do |home|
        args = machine_arguments(checkout, home)

        assert_equal 'gpt-6-astra', args.fetch(args.index('-m') + 1)
        assert_includes args, 'model_reasoning_effort="medium"'
      end
    end
  end

  def test_a_task_choice_wins_over_the_machine
    with_repository(codex_agent({})) do |*checkout|
      with_home([codex('model' => 'gpt-6-astra')]) do |home|
        args = machine_arguments(checkout, home, '--model', 'gpt-6-sol')

        assert_equal 'gpt-6-sol', args.fetch(args.index('-m') + 1)
      end
    end
  end

  # The runner applies the rule doctor applies: a machine entry for another model fills nothing.
  def test_a_machine_entry_for_another_model_fills_nothing
    with_repository(codex_agent('model' => 'gpt-6-sol')) do |*checkout|
      with_home([codex('model' => 'gpt-6-astra', 'effort' => 'high')]) do |home|
        args = machine_arguments(checkout, home, '--reviewer', 'codex/gpt-6-sol')

        assert_equal 'gpt-6-sol', args.fetch(args.index('-m') + 1)
        refute_includes args, 'model_reasoning_effort="high"'
      end
    end
  end

  # Break caught: a task's model took the effort the machine set for another model.
  def test_a_task_model_matches_like_a_repository_model
    with_repository(codex_agent({})) do |*checkout|
      with_home([codex('model' => 'gpt-6-astra', 'effort' => 'high')]) do |home|
        args = machine_arguments(checkout, home, '--model', 'gpt-6-sol')

        refute_includes args, 'model_reasoning_effort="high"'
      end
    end
  end

  # A fallback runs with the model and effort its machine entry names.
  def test_a_fallback_reviewer_runs_with_its_machine_values
    with_repository do |*checkout|
      with_home([codex('model' => 'gpt-6-astra', 'effort' => 'high')]) do |home|
        args = machine_arguments(checkout, home, '--reviewer', 'codex/gpt-6-astra')

        assert_equal 'gpt-6-astra', args.fetch(args.index('-m') + 1)
        assert_includes args, 'model_reasoning_effort="high"'
      end
    end
  end

  def test_a_malformed_machine_file_refuses_to_start
    with_repository(codex_agent({})) do |*checkout|
      with_home([codex, codex]) do |home|
        output, _error, status = run_with_home(checkout, home)

        refute_predicate status, :success?
        assert_includes JSON.parse(output).fetch('reason'), 'local-reviewers.yml'
      end
    end
  end

  # Break caught: an early return skipped the file for a reviewer the repository does not list.
  def test_a_malformed_machine_file_refuses_an_unlisted_reviewer
    with_repository do |*checkout|
      with_home([codex, codex]) do |home|
        output, _error, status = run_with_home(checkout, home)

        refute_predicate status, :success?
        assert_includes JSON.parse(output).fetch('reason'), 'local-reviewers.yml'
      end
    end
  end

  private

  def run_with_home(checkout, home, *options)
    root, base, head, bin = checkout
    Open3.capture3({ 'PATH' => "#{bin}:#{ENV.fetch('PATH')}", 'REVIEW_TRACE' => File.join(root, 'trace.json'),
                     'HOME' => home },
                   *COMMAND, 'review', 'run', '--root', root, '--base', base, '--head', head,
                   '--reviewer', 'codex', '--criteria-ref', base, *options)
  end

  def machine_arguments(checkout, home, *options)
    output, error, status = run_with_home(checkout, home, *options)
    assert_predicate status, :success?, "#{output}\n#{error}"
    File.unlink(JSON.parse(output).fetch('report'))
    JSON.parse(File.read(File.join(checkout.first, 'trace.json'))).fetch('args')
  end
end

require_relative 'evidence_fixture'

class MachineReviewersEvidenceTest < Minitest::Test
  include MachineReviewersFixture
  include EvidenceFixture

  # Evidence replays the recorded machine values, so another machine's file never supersedes it.
  def test_review_evidence_records_machine_values_and_binds_without_the_file
    with_checkout do |root, ref|
      list = [codex('model' => 'gpt-6-astra', 'effort' => 'high')]
      result = with_home(list) { |home| review_with_home(root, ref, home) }

      assert_equal({ 'reviewer' => 'codex', 'machine_model' => 'gpt-6-astra', 'machine_effort' => 'high' },
                   result.fetch('task_overrides'))
      assert_equal %w[REDACTED high],
                   result.fetch('public_settings').values_at('overrides.machine_model', 'overrides.machine_effort')
      bound = with_home(nil) { |home| with_env_home(home) { bind(root, ref, ref, result) } }
      assert_equal 'bound', bound.fetch('status')
    end
  end

  # A task choice wins, so the machine value it replaces is not recorded.
  def test_review_evidence_skips_machine_values_the_task_replaces
    with_checkout do |root, ref|
      result = with_home([codex('model' => 'gpt-6-sol', 'effort' => 'high')]) do |home|
        review_with_home(root, ref, home, model: 'gpt-6-sol')
      end

      assert_equal({ 'reviewer' => 'codex', 'model' => 'gpt-6-sol', 'machine_effort' => 'high' },
                   result.fetch('task_overrides'))
    end
  end

  # Evidence matches on the task's model, as the run does.
  def test_review_evidence_matches_on_the_task_model
    with_checkout do |root, ref|
      result = with_home([codex('model' => 'gpt-6-astra', 'effort' => 'high')]) do |home|
        review_with_home(root, ref, home, model: 'gpt-6-sol')
      end

      assert_equal({ 'reviewer' => 'codex', 'model' => 'gpt-6-sol' }, result.fetch('task_overrides'))
    end
  end

  # Break caught: the runner folds a reviewer value's case and applies the machine model; evidence did not.
  def test_review_evidence_reads_a_mixed_case_reviewer_like_the_run
    with_checkout do |root, ref|
      result = with_home([codex('model' => 'gpt-6-astra')]) do |home|
        review_with_home(root, ref, home, reviewer: 'Codex')
      end

      assert_equal 'gpt-6-astra', result.fetch('task_overrides').fetch('machine_model')
    end
  end

  # Evidence records what a fallback ran with, as it does for filled values.
  def test_review_evidence_records_a_fallback_reviewers_values
    with_checkout do |root, ref|
      result = with_home([grok]) { |home| review_with_home(root, ref, home, reviewer: 'grok/grok-4.7') }

      assert_equal({ 'reviewer' => 'grok/grok-4.7', 'machine_model' => 'grok-4.7' }, result.fetch('task_overrides'))
    end
  end

  # Break caught: a fresh host report checked for a fallback identity recorded settings it never used.
  def test_a_fresh_host_check_records_no_fallback_values
    with_checkout do |root, ref|
      result = with_home([grok]) do |home|
        review_with_home(root, ref, home, reviewer: 'grok/grok-4.7', action: 'check')
      end

      assert_equal({ 'reviewer' => 'grok/grok-4.7' }, result.fetch('task_overrides'))
    end
  end

  private

  def review_with_home(root, ref, home, reviewer: 'codex', **choices)
    with_env_home(home) do
      options = { root:, settings_ref: ref, repository: 'shakacode/shaka', reviewer:, model: choices[:model] }
      Shaka::Evidence::Review.start(options, action: choices.fetch(:action, 'run'))
                             .finish('status' => 'completed', 'head' => ref, 'reviewer' => reviewer)
    end
  end
end

require_relative 'doctor_probe_test'

class MachineReviewersProbeTest < Minitest::Test
  include MachineReviewersFixture
  include DoctorHelper
  include RepositoryConfigTestHelpers
  include DoctorProbeFixture

  # Break caught: the startup probe checks the CLI default while reviews run the machine's model.
  def test_the_probe_uses_the_model_this_machine_fills_in
    with_probe do |root, path, trace|
      write_codex(path, trace, success: true)
      with_home([codex('model' => 'gpt-6-astra')]) { |home| with_env_home(home) { probe(root, path, agent: codex) } }

      assert_includes JSON.parse(File.read(trace)).fetch('args'), 'gpt-6-astra'
    end
  end

  # A task that selected a fallback by name probes it with the fallback's own model.
  def test_a_named_fallback_is_probed_with_its_model
    with_probe do |root, path, trace|
      write_codex(path, trace, success: true)
      with_home([codex('model' => 'gpt-6-astra')]) do |home|
        with_env_home(home) do
          Shaka::Doctor::ReviewerProbe.new(root:, path:, timeout: LAUNCH_TIMEOUT, reviewers: [Shaka::ReviewAttestation.parse('codex/gpt-6-astra')])
                                      .call('local_review_agents' => [claude])
        end
      end

      assert_includes JSON.parse(File.read(trace)).fetch('args'), 'gpt-6-astra'
    end
  end
end
