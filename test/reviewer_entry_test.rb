# frozen_string_literal: true

require_relative 'review_agent_settings_test'
require_relative 'reviewer_command_fixture'
require 'shaka/repository_config/reviewer_entry'
require 'shaka/reviewer_selection'
require 'shaka/doctor/cli_inventory'

# A reviewer entry written with `cli` reads exactly as the provider and model family pair it names,
# through every command that reads the list.
class ReviewerEntryTest < Minitest::Test
  include ReviewAgentSettingsFixture
  include ReviewerCommandFixture

  Entry = Shaka::RepositoryConfig::ReviewerEntry
  SETTINGS = { 'model' => 'gpt-6-sol', 'effort' => 'medium' }.freeze

  # Each row is one reviewer list written three ways that must read alike.
  SPELLINGS = {
    'one reviewer' => [
      [{ 'provider' => 'openai', 'model_family' => 'codex', **SETTINGS }],
      [{ 'cli' => 'codex', **SETTINGS }],
      [{ 'cli' => 'codex', 'provider' => 'openai', 'model_family' => 'codex', **SETTINGS }]
    ],
    'two reviewers' => [
      [{ 'provider' => 'anthropic', 'model_family' => 'claude' },
       { 'provider' => 'openai', 'model_family' => 'codex', **SETTINGS }],
      [{ 'cli' => 'claude' }, { 'cli' => 'codex', **SETTINGS }],
      [{ 'cli' => 'claude', 'provider' => 'anthropic' }, { 'cli' => 'codex', 'model_family' => 'codex', **SETTINGS }]
    ]
  }.freeze

  # Break caught: a `cli` entry validates but a reader that skips the schema finds no provider or
  # model family, so selection, doctor, or launch treats it differently from the written pair.
  def test_every_spelling_reads_alike_in_seam_check_reviewer_and_launch
    SPELLINGS.each do |name, spellings|
      readings = spellings.map { |agents| readings(agents) }

      readings.drop(1).each { |reading| assert_equal readings.first, reading, name }
      assert_equal %w[openai codex], readings.first.fetch(:seam).last.values_at('provider', 'model_family'), name
    end
  end

  def test_launch_receives_the_model_and_effort_of_a_cli_entry
    args = launch_arguments([{ 'cli' => 'codex', **SETTINGS }])

    assert_equal 'gpt-6-sol', args.fetch(args.index('-m') + 1)
    assert_includes args, 'model_reasoning_effort="medium"'
  end

  REFUSED = {
    [{ 'cli' => 'gemini' }] => 'cli must be one of claude, codex, grok, agy, openrouter',
    [{ 'cli' => 'agy', 'model_family' => 'agy' }] => 'model_family agy disagrees with cli agy, which runs gemini',
    [{ 'cli' => 'openrouter', 'provider' => 'openrouter' }] =>
      'provider openrouter disagrees with cli openrouter, which runs deepseek',
    [{ 'cli' => 'claude' }, { 'provider' => 'Anthropic', 'model_family' => 'Claude' }] => 'repeats claude',
    [{ 'model_family' => 'claude' }] => 'missing review.local_review_agents[0] key: provider',
    [{ 'cli' => 'codex', 'model_family' => 'codex/x' }] => "model_family must not contain '/'"
  }.freeze

  def test_seam_check_refuses_a_conflicting_or_incomplete_entry
    REFUSED.each do |agents, message|
      _payload, error, status = seam_check(agents)

      refute_predicate status, :success?, agents.inspect
      assert_includes error, message
    end
  end

  # 1.x keeps accepting what it accepted before `cli` existed, including a pair no CLI runs.
  def test_an_entry_without_cli_reads_as_written
    entry = Entry.new({ 'provider' => 'Acme', 'model_family' => 'custom', 'model' => 'm1' }, 'entry')

    assert_equal({ 'provider' => 'Acme', 'model_family' => 'custom', 'model' => 'm1' }, entry.to_h)
  end

  # Break caught: an invalid entry, which `seam check` reports, stops a review that never uses it,
  # or lends its model to the reviewer its written pair names instead of that reviewer's own entry.
  def test_an_invalid_unused_entry_does_not_stop_another_reviewers_launch
    conflicting = { 'cli' => 'claude', 'provider' => 'openai', 'model_family' => 'codex', 'model' => 'gpt-6-astra' }
    [{ 'provider' => 'anthropic' }, { 'cli' => 'agy', 'model_family' => 'agy' }, conflicting].each do |invalid|
      args = launch_arguments([invalid, { 'cli' => 'codex', **SETTINGS }])

      assert_equal 'gpt-6-sol', args.fetch(args.index('-m') + 1), invalid.inspect
    end
  end

  # Each CLI resolves to the identity whose reviewer launches that same executable.
  def test_the_cli_table_names_exactly_the_supported_reviewers
    assert_equal Shaka::ReviewerSelection::SUPPORTED_REVIEWERS.sort, Entry::CLIS.values.map { it.join('/') }.sort
    Shaka::Doctor::CliInventory::SETUP.each do |identity, (executable, *)|
      next assert_equal(Entry::OPENCODE, identity) if executable == Entry::OPENCODE

      assert_equal identity, Entry::CLIS.fetch(executable).join('/')
    end
    assert_equal %w[deepseek openrouter], Entry::CLIS.fetch('openrouter')
  end

  private

  def readings(agents)
    { seam: seam_check(agents).first.fetch('review').fetch('local_review_agents'),
      reviewer: reviewer_output(agents), launch: launch_arguments(agents) }
  end

  def seam_check(agents)
    ReviewerCommandFixture.instance_method(:with_repository).bind_call(self) do |root|
      rewrite_reviewers(root, agents)
      output, error, status = Open3.capture3(*SHAKA_COMMAND, 'seam', 'check', '--root', root)
      [(JSON.parse(output) if status.success?), error, status]
    end
  end

  def reviewer_output(agents)
    ReviewerCommandFixture.instance_method(:with_repository).bind_call(self) do |root|
      rewrite_reviewers(root, agents)
      reviewer(root, '--implementer', 'grok', '--count', agents.size.to_s)
    end
  end

  # The run reads the list from the trusted commit without the schema, as every local review does. The
  # value names the entry's model, since a bare `codex` is a different reviewer.
  def launch_arguments(agents)
    ReviewPromptFileFixture.instance_method(:with_repository)
                           .bind_call(self, { 'local_review_agents' => agents }) do |root, base, head, bin|
      arguments = codex_arguments(root, base, head, bin, '--reviewer', 'codex/gpt-6-sol').first
      arguments.reject { it.start_with?('/') || it.include?(root) }
    end
  end
end
