# frozen_string_literal: true

require_relative 'review_prompt_file_test'
require_relative 'support/post_implementation_fixture'
require 'shaka/configuration/settings_preview'

module SettingsPreviewHintHelpers
  private

  def select_hint_ref(root, base, bin, id)
    env = { 'PATH' => "#{bin}:#{ENV.fetch('PATH')}", 'HOME' => bin }
    output, error, status = Open3.capture3(env, *ReviewPromptFileFixture::COMMAND, 'reviewer', '--root', root, '--ref',
                                           base, '--implementer', 'claude', '--prefer', id)
    assert_predicate status, :success?, error
    JSON.parse(output).fetch('considered').find { it['reviewer'] == id }.fetch('hint_ref')
  end

  def assert_stale_hint_refused(root, base, head, bin, stale_ref)
    ledger = File.join(bin, 'ledger.json')
    output, _error, status = run_review(root, base, head, bin, '--ledger', ledger, '--reviewer', 'codex/preview-model',
                                        '--used-hint', stale_ref)
    refute_predicate status, :success?
    assert_setup_refusal(JSON.parse(output), root, ledger)
    refute_includes output, 'Preview only'
    refute_includes output, 'Team only'
  end

  def assert_setup_refusal(result, root, ledger)
    assert_equal %w[not_completed setup_failure], result.values_at('status', 'failure_stage')
    refute result.fetch('attempted')
    assert_includes result.fetch('reason'), 'rerun shaka reviewer'
    refute_path_exists File.join(root, 'trace.json')
    refute_path_exists ledger
  end

  def assert_private_preview_hint(hint_ref)
    assert_match(%r{\Awithheld:codex/preview-model:\h{32}\z}, hint_ref)
    refute_includes hint_ref, 'Preview only'
  end

  def assert_withheld_review(root, base, head, bin, hint_ref)
    ledger = File.join(bin, 'ledger.json')
    output, error, status = run_review(root, base, head, bin, '--ledger', ledger, '--used-hint', hint_ref,
                                       '--reviewer', 'codex/preview-model')
    assert_predicate status, :success?, "#{output} #{error}"
    assert_nil Shaka::Configuration::SettingsPreview.ref(root:)
    assert_equal 'Withheld (private settings)', JSON.parse(output)['selection_hint']
    refute_includes File.read(ledger), 'Preview only'
  end

  def assert_reselected_team_hint(root, base, head, bin)
    team_ref = select_hint_ref(root, base, bin, 'codex/preview-model')
    assert_match(%r{\Apublic:codex/preview-model:\h{32}\z}, team_ref)
    output, error, status = run_review(root, base, head, bin, '--reviewer', 'codex/preview-model',
                                       '--used-hint', team_ref)
    assert_predicate status, :success?, "#{output} #{error}"
    assert_equal 'Team only', JSON.parse(output).fetch('selection_hint')
  end
end

class SettingsPreviewReviewTest < Minitest::Test
  include ReviewPromptFileFixture
  include SettingsPreviewHintHelpers

  def test_preview_prompt_model_and_round_cap_reach_the_reviewer
    with_repository({ 'replacement_prompt_file' => '.agents/review-prompt.md' }) do |root, base, _head, bin|
      head = start_preview(root, bin)
      ledger = File.join(bin, 'ledger.json')
      output, error, status = run_review(root, base, head, bin, '--ledger', ledger, '--reviewer', 'codex/preview-model')
      assert_predicate status, :success?, "#{output} #{error}"
      assert_equal 20, JSON.parse(File.read(ledger))['local_max_rounds']
      assert_preview_inputs(root, JSON.parse(output))
    end
  end

  def test_stopping_preview_after_reading_settings_keeps_its_hint_private
    with_repository do |root, base, _head, bin|
      head = start_preview(root, bin)
      hint_ref = select_hint_ref(root, base, bin, 'codex/preview-model')
      assert_private_preview_hint(hint_ref)
      stop_after_read(bin, head)
      assert_withheld_review(root, base, head, bin, hint_ref)
    end
  end

  def test_stopping_preview_before_launch_refuses_stale_hint_reference
    team = [{ 'cli' => 'codex', 'model' => 'preview-model', 'hint' => 'Team only' }]
    with_repository({ 'local_review_agents' => team }) do |root, base, _head, bin|
      head = start_preview(root, bin)
      stale_ref = select_hint_ref(root, base, bin, 'codex/preview-model')
      Shaka::Configuration::SettingsPreview.new(root:).stop
      assert_stale_hint_refused(root, base, head, bin, stale_ref)
      assert_reselected_team_hint(root, base, head, bin)
    end
  end

  def test_settings_ref_preview_review_keeps_hint_withheld
    with_repository({ 'replacement_prompt_file' => '.agents/review-prompt.md' }) do |root, base, _head, bin|
      head = start_preview(root, bin)
      hint_ref = select_hint_ref(root, base, bin, 'codex/preview-model')
      output, error, status = run_review(root, base, head, bin, '--settings-ref', base, '--repository', 'owner/repo',
                                         '--reviewer', 'codex/preview-model', '--used-hint', hint_ref)
      assert_predicate status, :success?, "#{output} #{error}"
      assert_equal ['Withheld (private settings)', 'Local settings preview (private source)'],
                   JSON.parse(output).values_at('selection_hint', 'prompt_source')
      refute_includes output, 'Preview only'
    end
  end

  private

  def start_preview(root, bin)
    head = preview_review(root)
    fake_codex(bin, head)
    Shaka::Configuration::SettingsPreview.new(root:).start(head)
    yield head if block_given?
    head
  end

  # Stop the preview between reading its settings and returning the bytes to the runner.
  def stop_after_read(bin, head)
    write_executable(bin, 'git', <<~SH)
      #!/bin/sh
      case "$*" in
        *"show #{head}:.agents/shaka/config.yml")
          #{TEST_GIT} "$@" || exit 1
          rm "$2/.git/shaka-settings-preview.json"
          ;;
        *) exec #{TEST_GIT} "$@" ;;
      esac
    SH
  end

  def preview_review(root)
    path = File.join(root, '.agents/shaka/config.yml')
    data = YAML.safe_load_file(path)
    data['review']['local_max_rounds'] = 20
    data['review']['local_review_agents'] = [{ 'provider' => 'openai', 'model_family' => 'codex',
                                               'model' => 'preview-model', 'hint' => 'Preview only' }]
    File.write(path, YAML.dump(data))
    commit!(root, 'preview settings')
    git!(root, 'rev-parse', 'HEAD').strip
  end

  def assert_preview_inputs(root, result)
    assert_equal 'Local settings preview (private source)', result['prompt_source']
    trace = JSON.parse(File.read(File.join(root, 'trace.json')))
    assert_includes trace['args'].each_cons(2).to_a, ['-m', 'preview-model']
    assert_includes trace['prompt'].split('SUPPORTING SOURCE DATA').first, 'Candidate instructions'
  end

  def fake_codex(bin, head)
    write_executable(bin, 'codex', <<~RUBY)
      #!/usr/bin/env ruby
      require 'json'
      File.write(ENV.fetch('REVIEW_TRACE'), JSON.generate(prompt: STDIN.read, args: ARGV))
      File.write(ARGV.fetch(ARGV.index('-o') + 1),
                 "REVIEWED #{head} BY codex MODEL preview-model PROVIDER openai EFFORT UNKNOWN FINDINGS 0\n")
    RUBY
  end
end

class SettingsPreviewCheckpointTest < Minitest::Test
  include PostImplementationFixture

  def test_explicitly_selected_preview_can_disable_the_checkpoint
    with_repository do |root, base, _head, bin|
      head = preview_checkpoint(root)
      fake_checkpoint(bin, head)
      Shaka::Configuration::SettingsPreview.new(root:).start(head)
      result, status = run_checkpoint(root, base, head, bin)
      assert_predicate status, :success?, result.inspect
      assert_equal 'opted_out', result['status']
      refute_path_exists File.join(root, 'trace.json')
    end
  end

  private

  def preview_checkpoint(root)
    path = File.join(root, '.agents/shaka/config.yml')
    data = YAML.safe_load_file(path)
    data['checkpoint'] = { 'enabled' => false, 'model' => 'preview-model',
                           'replacement_prompt_file' => '.agents/private-checkpoint.md' }
    File.write(File.join(root, '.agents/private-checkpoint.md'), 'Assess the intended outcome.')
    File.write(path, YAML.dump(data))
    commit!(root, 'preview checkpoint')
    git!(root, 'rev-parse', 'HEAD').strip
  end
end
