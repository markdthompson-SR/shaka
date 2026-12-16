# frozen_string_literal: true

require_relative 'test_helper'
require 'shaka/finish/reread'
require_relative 'finish_command_test'

# What a finish does when a reread before publication differs from the read its evidence came from.
class FinishRereadTest < Minitest::Test
  HEAD = 'a' * 40
  FIX = 'f' * 40
  BEFORE = { 'head' => HEAD, 'base' => 'main', 'base_head' => 'b' * 40, 'merge_base' => 'c' * 40,
             'draft' => false, 'hosted_checks' => { 'states' => [%w[validate pass link]] } }.freeze

  def decide(now = {}, **) = Shaka::Finish::Reread.decide(BEFORE, BEFORE.merge(now), **)['action']

  def test_nothing_changed_continues
    assert_equal 'continue', decide
  end

  def test_only_hosted_check_results_changed_refreshes_the_description_and_checkpoint
    assert_equal 'refresh', decide({ 'hosted_checks' => { 'states' => [%w[validate fail link]] } })
  end

  def test_new_pending_qa_refreshes_the_merge_recommendation
    assert_equal 'refresh', decide({ 'qaRequired' => true, 'requiredLabelsPending' => ['qa-approved'] })
  end

  # Even the finish's own fix starts over, so review and checkpoint evidence always name the head they read.
  def test_any_new_head_starts_over
    assert_equal 'restart', decide({ 'head' => FIX })
  end

  def test_a_retarget_starts_over
    assert_equal 'restart', decide({ 'base' => 'release' })
  end

  def test_a_base_that_moved_restarts_only_when_the_merge_base_moved
    assert_equal 'continue', decide({ 'base_head' => 'd' * 40 })
    assert_equal 'restart', decide({ 'base_head' => 'd' * 40, 'merge_base' => 'd' * 40 })
  end

  # The checkpoint needs the merge base, so a plan without one never publishes, and a fetch recovers it.
  def test_a_missing_merge_base_asks_for_a_fetch_until_it_is_known
    assert_equal 'fetch_base', decide({ 'merge_base' => nil })
    unknown = BEFORE.merge('merge_base' => nil)
    assert_equal 'refresh', Shaka::Finish::Reread.decide(unknown, BEFORE)['action']
    assert_equal 'restart', Shaka::Finish::Reread.decide(unknown, BEFORE.merge('base_head' => 'd' * 40))['action']
  end

  # Recovering the merge base would save the new plan as the baseline, so the draft must stop first.
  def test_a_draft_stops_even_while_the_merge_base_is_recovered
    unknown = BEFORE.merge('merge_base' => nil)

    assert_equal 'stop', Shaka::Finish::Reread.decide(unknown, BEFORE.merge('draft' => true))['action']
  end

  def test_a_draft_the_finish_did_not_make_stops
    assert_equal 'stop', decide({ 'draft' => true })
    assert_equal 'continue', decide({ 'draft' => true }, drafted: true)
  end
end

# The finish command compares a reread with a saved plan only when asked.
class FinishRereadCommandTest < Minitest::Test
  include FinishCommandCapture

  def test_a_reread_since_an_earlier_plan_names_what_to_do
    Dir.mktmpdir do |directory|
      before = File.join(directory, 'plan.json')
      output, = capture { Shaka::Finish::Command.run(['acme/app', '7'], runner: finish_runner(FinishTest::PULL)) }
      File.write(before, output)

      output, status = capture do
        Shaka::Finish::Command.run(['acme/app', '7', '--reread', '--since', before], runner: finish_runner(FinishTest::PULL))
      end

      # The checkout lacks these commits, so the merge base is unknown and nothing may publish yet.
      assert_equal [0, 'fetch_base'], [status, JSON.parse(output).dig('reread', 'action')]
    end
  end

  def test_a_saved_plan_of_another_pr_is_refused
    Dir.mktmpdir do |directory|
      other = File.join(directory, 'plan.json')
      File.write(other, JSON.generate('url' => 'https://github.com/acme/app/pull/8'))

      _output, status = capture do
        Shaka::Finish::Command.run(['acme/app', '7', '--reread', '--since', other],
                                   runner: finish_runner(FinishTest::PULL))
      end

      assert_equal 1, status
    end
  end

  def test_errors_never_print_url_credentials
    failing = ->(*, **) { ['', 'fatal: https://user:token-123@github.com/acme/app.git refused', FinishTest::STATUS.new(1)] }

    _output, status = capture { Shaka::Finish::Command.run(['acme/app', '7'], runner: failing) }

    assert_equal 1, status
    refute_includes @stderr.string, 'token-123'
    assert_includes @stderr.string, 'github.com/acme/app'
  end

  def test_reread_flags_need_a_reread_and_push_takes_none
    [%w[--since plan.json], %w[--drafted], %w[--reread --drafted], %w[--push],
     %w[--reread --since p --push]].each do |flags|
      _output, status = capture { Shaka::Finish::Command.run(['acme/app', '7', *flags], runner: ->(*) { flunk }) }

      assert_equal 1, status, flags.join(' ')
    end
  end
end
