# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'reviewer_command_fixture'
require 'shaka/selection_hint'

# The agent weighs the text. The command still enforces availability, count and provider preference.
class ReviewerHintTest < Minitest::Test
  include ReviewerCommandFixture

  ENTRIES = [{ 'cli' => 'claude' },
             { 'cli' => 'claude', 'model' => 'claude-sonnet-5-5', 'hint' => 'Ruby changes' },
             { 'cli' => 'codex', 'hint' => 'Documentation' }].freeze
  SONNET = 'claude/claude-sonnet-5-5'

  def test_seam_checks_characters_and_one_nonblank_line
    with_repository do |root|
      [nil, 3, false, [], {}, '', " \u3000", "a\nb", "a\rb", "a\u2028b", "a\0b", 'é' * 201].each do |bad|
        _, error, status = seam(root, bad)
        refute_predicate status, :success?
        assert_includes error, 'local_review_agents[0].hint'
      end
      output, error, status = seam(root, 'é' * 200)
      assert_predicate status, :success?, error
      assert_equal 'é' * 200, JSON.parse(output).dig('review', 'local_review_agents', 0, 'hint')
    end
  end

  def test_coverage_exposes_alternatives_but_runs_one_per_provider
    with_repository do |root|
      rewrite_reviewers(root, ENTRIES, coverage: %w[anthropic openai])
      first = reviewer(root, '--implementer', 'codex')
      assert_equal %w[claude codex], first.fetch('reviewers')
      assert_equal([nil, 'Ruby changes', 'Documentation'], first.fetch('considered').map { it['hint'] })
      chosen = reviewer(root, '--implementer', 'codex', '--prefer', SONNET)
      assert_equal [SONNET, 'codex'], chosen.fetch('reviewers')
      assert_empty chosen.dig('provider_coverage', 'gaps')
    end
  end

  def test_preference_cannot_override_availability_or_first_provider
    with_repository do |root|
      rewrite_reviewers(root, ENTRIES)
      args = ['--implementer', 'codex', '--prefer', 'codex', '--prefer', SONNET]
      assert_equal [SONNET], reviewer(root, *args).fetch('reviewers')
      result = reviewer(root, *args, '--unavailable', SONNET)
      assert_equal ['claude'], result.fetch('reviewers')
      assert_equal 'Ruby changes', result.fetch('considered').find { it['reviewer'] == SONNET }.fetch('hint')
    end
  end

  def test_selection_hint_attaches_only_to_chosen_hinted_reviewers
    ref = 'a' * 40
    considered = [{ 'reviewer' => 'claude', 'reason' => 'available' },
                  { 'reviewer' => SONNET, 'reason' => 'available', 'hint' => 'Ruby changes' },
                  { 'reviewer' => 'codex', 'reason' => 'available', 'hint' => 'Documentation' }]
    attached = Shaka::SelectionHint.attach({ 'outcome' => 'different_provider', 'reviewers' => [SONNET],
                                             'considered' => considered }, mode: 'trusted/team', ref:)
    assert_equal([nil, true, nil], attached.map { it['hint_ref']&.start_with?("public:#{SONNET}:") })
    fallback = Shaka::SelectionHint.attach({ 'outcome' => 'same_model', 'reviewers' => [SONNET],
                                             'considered' => considered }, mode: 'trusted/team', ref:)
    assert_equal([nil, nil, nil], fallback.map { it['hint_ref'] })
  end

  def test_machine_fallback_joins_preferred_hinted_reviewer
    with_repository do |root|
      entries = [ENTRIES[1], { 'cli' => 'codex', 'model' => 'gpt-6.2-sol' }, ENTRIES[2]]
      rewrite_reviewers(root, entries, coverage: %w[anthropic openai])
      result = select_with_fallback(root, 'claude/claude-opus-5-5')
      assert_equal ['codex', 'claude/claude-opus-5-5'], result['reviewers']
      assert_equal ['claude/claude-opus-5-5'], result['fallbacks']
      assert_fallback_hints(result['considered'], 'claude/claude-opus-5-5')
    end
  end

  def test_resolve_requires_criteria_ref
    error = assert_raises(Shaka::Error) do
      Shaka::SelectionHint.resolve!('public:codex:0', mode: nil, ref: nil, reviewer: 'codex', hint: 'Docs')
    end
    assert_includes error.message, '--criteria-ref'
  end

  private

  def assert_fallback_hints(considered, fallback_id)
    rows = considered.to_h { [it['reviewer'], it] }
    assert_equal 'Documentation', rows['codex']['hint']
    assert_nil rows[fallback_id]['hint_ref']
  end

  def select_with_fallback(root, fallback_id)
    Dir.mktmpdir('shaka-home') do |home|
      write_machine_reviewers(home, [{ 'cli' => 'claude', 'model' => fallback_id.split('/').last }])
      env = { 'PATH' => ReviewerCliStubs.path('/usr/bin:/bin'), 'OPENROUTER_API_KEY' => nil,
              'SHAKA_RUBY' => RbConfig.ruby, 'HOME' => home }
      output, error, status = Open3.capture3(env, *COMMAND, 'reviewer', '--root', root, '--implementer', 'grok',
                                             '--prefer', 'codex', '--unavailable', SONNET)
      assert_predicate status, :success?, error
      JSON.parse(output)
    end
  end

  def write_machine_reviewers(home, reviewers)
    path = File.join(home, '.agents/shaka/local-reviewers.yml')
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, YAML.dump('version' => 1, 'reviewers' => reviewers))
  end

  def seam(root, hint)
    rewrite_reviewers(root, [{ 'cli' => 'claude', 'hint' => hint }])
    Open3.capture3(*COMMAND, 'seam', 'check', '--root', root, '--local')
  end
end
