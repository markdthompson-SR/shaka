# frozen_string_literal: true

require 'json'
require 'yaml'
require_relative 'test_helper'
require_relative '../eval/lib/shaka/evaluation/review_replay'

# A source repository with settings commits, the real helper, and a fake Codex CLI that records each review.
module ReviewReplayPromptFixture
  private

  def settings_commit(arm, entry)
    prompt = ".agents/shaka/#{arm}-prompt.md"
    agent = { 'provider' => 'openai', 'model_family' => 'codex', 'replacement_prompt_file' => prompt }.merge(entry)
    config = { 'version' => 1, 'merge' => { 'preference' => 'ask' },
               'review' => { 'required' => 'none', 'local_review_agents' => [agent] } }
    commit('AGENTS.md' => 'shared criteria', prompt => "#{arm.capitalize} instructions\n",
           '.agents/shaka/config.yml' => YAML.dump(config))
  end

  def helper
    path = File.join(@directory, 'shaka')
    File.write(path, "#!/bin/sh\nexec #{SHAKA_COMMAND.map { |part| "'#{part}'" }.join(' ')} \"$@\"\n", perm: 0o700)
    path
  end

  # Records what each review received and closes with the line the review asks for.
  def fake_codex
    trace = File.join(@directory, 'trace.jsonl')
    File.write(File.join(@bin, 'codex'), <<~RUBY, perm: 0o755)
      #!/usr/bin/env ruby
      require 'json'
      prompt = STDIN.read
      model = ARGV[ARGV.index('-m') + 1] if ARGV.include?('-m')
      File.write(#{trace.inspect}, JSON.generate(prompt:, argv: ARGV, model:) + "\\n", mode: 'a')
      line = prompt[/REVIEWED [0-9a-f]{40} BY .+? EFFORT \\S+/]
      File.write(ARGV.fetch(ARGV.index('-o') + 1), "no findings\\n\#{line} FINDINGS 0\\n")
    RUBY
  end

  def commit(files)
    files.each do |path, content|
      FileUtils.mkdir_p(File.dirname(File.join(@source, path)))
      File.write(File.join(@source, path), content)
    end
    git('add', '.')
    git('-c', 'user.name=Test', '-c', 'user.email=test@example.com', 'commit', '--quiet', '-m', 'change')
    git('rev-parse', 'HEAD')
  end

  def git(*args)
    output, status = Open3.capture2(TEST_GIT, '-C', @source, *args)
    raise "git #{args.join(' ')} failed" unless status.success?

    output.strip
  end
end

# A prompt-only replay runs the real helper's `review run` on two settings commits, so each arm must reach the
# settings entry that names its reviewer and send that entry's prompt.
class EvaluationReviewReplayPromptTest < Minitest::Test
  include ReviewReplayPromptFixture

  def setup
    @directory = Dir.mktmpdir
    @source = File.join(@directory, 'source')
    @bin = File.join(@directory, 'bin')
    FileUtils.mkdir_p([@source, @bin])
    git('init', '--quiet', '--template=')
    @row = { 'id' => 'r01', 'base' => commit('subject.rb' => 'before'), 'head' => commit('subject.rb' => 'after') }
    fake_codex
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  def test_each_arm_sends_the_prompt_of_an_entry_that_names_its_model
    replay_with(entry: { 'model' => 'gpt-test' })

    assert_arm_prompts
    assert_equal ['codex/gpt-test'] * 2, reviewers
  end

  # One commit pins the model and the other names none, so the arms send different reviewer values.
  def test_each_arm_takes_the_entry_its_own_settings_commit_holds
    replay_with(entry: { 'model' => 'gpt-test' }, candidate_entry: {})

    assert_arm_prompts
    assert_equal %w[codex/gpt-test codex], reviewers
  end

  def test_refuses_a_reviewer_value_the_review_command_would_refuse_before_signing_in
    assert_raises(ArgumentError) { replay_for({}, reviewer: 'openai/codex') }
  end

  # `review run --model` passes on a model no CLI/MODEL value can spell, so the arm keeps the bare CLI.
  def test_a_model_no_reviewer_value_can_spell_launches_with_the_bare_cli
    replay = replay_for({ 'model' => 'gpt-test' }, model: 'local@preview')

    assert_equal({ baseline: 'codex', candidate: 'codex' }, replay.send(:reviewer_values))
  end

  # The helper would launch the pinned spelling, so the arm would not run the model it names.
  def test_refuses_a_pin_spelled_differently_from_the_arm_model
    replay = replay_for({ 'model' => 'GPT-TEST' })

    assert_raises(ArgumentError) { replay.send(:reviewer_values) }
  end

  # A model comparison keeps both arms on the same repository entry.
  def test_a_model_comparison_keeps_the_bare_cli_in_both_arms
    replay = replay_for({ 'model' => 'gpt-test' }, candidate_model: 'gpt-other')

    assert_equal({ baseline: 'codex', candidate: 'codex' }, replay.send(:reviewer_values))
  end

  private

  # Who each arm's completed review closed as, baseline first, and the model the CLI launched with.
  def reviewers
    results = arm_results
    assert_equal(%w[completed completed], results.map { |result| result.fetch('status') })
    assert_equal(%w[gpt-test gpt-test], @traces.map { |trace| trace.fetch('model') })
    results.map { |result| Shaka::ReviewAttestation.label(result.fetch('reviewer')) }
  end

  def arm_results
    records = Dir.glob(File.join(@directory, '*.json')).map { |path| JSON.parse(File.read(path)) }
    records.sort_by { |record| record.fetch('arm') }.map { |record| record.fetch('result') }
  end

  def replay_with(entry:, candidate_entry: entry)
    replay_for(entry, candidate_entry:).run([@row])
    @traces = File.readlines(File.join(@directory, 'trace.jsonl')).map { |line| JSON.parse(line) }
  end

  # The first case runs the baseline arm first.
  def assert_arm_prompts
    prompts = @traces.map { |trace| trace.fetch('prompt').split('SUPPORTING SOURCE DATA').first }

    assert_equal 2, prompts.size
    assert_includes prompts.first, 'Baseline instructions'
    refute_includes prompts.first, 'Candidate instructions'
    assert_includes prompts.last, 'Candidate instructions'
    refute_includes prompts.last, 'Baseline instructions'
  end

  def replay_for(entry, candidate_entry: entry, reviewer: 'codex', model: 'gpt-test', candidate_model: model)
    baseline = settings_commit('baseline', entry)
    candidate = settings_commit('candidate', candidate_entry)
    options = { source: @source, directory: @directory, reviewer:, helper: helper,
                baseline: { criteria: baseline, model: }, candidate: { criteria: candidate, model: candidate_model },
                budget: File.join(@directory, 'budget'), scope: '1', cap: 5,
                limits: { 'monthly' => 200, 'pr' => 15, 'nightly' => 5 } }
    stubbed(Shaka::Evaluation::ReviewReplay.new(options))
  end

  # Signs in nowhere, finds the fake CLI first on PATH, and prices each call at nothing.
  def stubbed(replay)
    bin = @bin
    replay.define_singleton_method(:verify_login) do
      home = File.join(@scratch, 'home')
      Dir.mkdir(home)
      @environment.merge!('PATH' => "#{bin}:#{ENV.fetch('PATH')}", 'HOME' => home,
                          'CODEX_HOME' => File.join(home, '.codex'))
    end
    replay.define_singleton_method(:usage_for) { |_| { 'cache_neutral_dollars' => 0, 'billed_dollars' => 0 } }
    replay
  end
end
