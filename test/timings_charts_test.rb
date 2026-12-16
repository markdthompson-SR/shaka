# frozen_string_literal: true

require_relative 'test_helper'
require 'time'
require 'shaka/publication/timings_details'

# The timings comment opens with where the time went and one row per round of checks.
class TimingsChartsTest < Minitest::Test
  OPENED = Time.utc(2026, 10, 18, 8, 0)

  def at(minutes) = OPENED + (minutes * 60)

  def step(command, minute, minutes, exit: 0)
    { 'command' => command, 'at' => at(minute).iso8601, 'duration_ms' => minutes * 60_000, 'exit' => exit }
  end

  def timeline(steps, waiting_ms: nil)
    { 'opened' => OPENED, 'merged' => at(100), 'labels' => [], 'steps' => steps,
      'agent_time' => waiting_ms ? [session(waiting_ms)] : [] }
  end

  def session(waiting_ms)
    { 'active_ms' => 0, 'model_ms' => 0, 'tools' => {}, 'waiting_ms' => waiting_ms, 'between_turns_ms' => 0 }
  end

  def comment(steps, **) = Shaka::TimingsDetails.comment(timeline(steps, **), 'UTC')

  ROUNDS = [['evidence run', 10, 10, 1], ['evidence run', 21, 9, 0], ['review run', 30, 5, 0], ['review run', 31, 5, 0],
            ['evidence run', 40, 10, 0], ['review run', 50, 2, 0], ['post-implementation run', 55, 1, 0]].freeze

  def rounds = ROUNDS.map { |command, minute, minutes, exit| step(command, minute, minutes, exit:) }

  def test_the_squares_split_the_time_by_what_it_waited_on
    text = comment([step('evidence run', 0, 50)], waiting_ms: 25 * 60_000)
    assert_includes text, '### Where the time went · 1h 40m'
    assert_includes text, "\n\n#{'🟦' * 10}#{'🟨' * 5}#{'🟩' * 5}\n\n"
    assert_includes text, '| 🟦 Local checks | 50m | 50% | 1 validation run |'
    assert_includes text, '| 🟨 Waiting on a person | ~25m | 25% | ~25m answering the agent in chat, ' \
                          'reported as a total |'
  end

  def test_labelled_waits_count_only_where_no_check_ran
    labels = [{ 'name' => 'awaiting-answer', 'added' => true, 'at' => at(10) },
              { 'name' => 'awaiting-answer', 'added' => false, 'at' => at(40) }]
    text = Shaka::TimingsDetails.comment(timeline([step('evidence run', 20, 20)]).merge('labels' => labels), 'UTC')
    assert_includes text, '| 🟨 Waiting on a person | 10m | 10% | 10m labelled waits |'
  end

  def test_every_square_goes_to_some_part
    parts = [['Local checks', 1, ''], ['Waiting on a person', 1, ''], ['Agent', 1, '']]
    assert_equal 20, Shaka::TimingsDetails::TimeSplit.squares(parts, 3).each_char.count
  end

  def test_a_round_ends_at_its_review_and_a_checkpoint_closes_one
    text = comment(rounds)
    assert_includes text, '### Rounds · 2'
    assert_includes text, '| 1 | 10-18 08:10 | — | 10m ✗, 9m ✓ | 6m | — |'
    assert_includes text, '| 2 | 10-18 08:40 | 4m | 10m ✓ | 2m | 1m |'
    assert_includes text, '| 🟦 Local checks | 38m | 38% | 3 validation runs, 3 review runs, 1 checkpoint run |'
  end

  def test_the_old_timeline_and_tables_stay_folded_below_the_charts
    text = comment(rounds)
    assert_operator text.index('### Rounds'), :<, text.index(Shaka::TimingsDetails::FOLD)
    assert_match(%r{^</details>\n\n<!-- timeline-steps \{.+\} -->\z}, text, 'the hidden lines follow the fold')
    assert_includes text, '| Stretch | From | To | Time |'
  end

  def test_a_review_starting_in_the_same_second_stays_in_its_round
    text = comment([step('review run', 10, 2), step('evidence run', 10, 0)])
    assert_includes text, '### Rounds · 1'
  end

  def test_a_failed_checkpoint_stays_in_the_round_it_retries
    text = comment([step('post-implementation run', 10, 1, exit: 1), step('post-implementation run', 12, 1, exit: 1),
                    step('evidence run', 20, 10), step('post-implementation run', 40, 2)])
    assert_includes text, '### Rounds · 1'
    assert_includes text, '| 1 | 10-18 08:10 | — | 10m ✓ | — | 4m, 2 ✗ |'
  end

  def test_no_steps_means_no_rounds_table
    refute_includes comment([]), '### Rounds'
  end

  def test_a_chart_that_cannot_be_drawn_leaves_the_folded_tables
    rounds_chart = Shaka::TimingsDetails::Rounds.singleton_class
    rounds_chart.alias_method(:drawn_table, :table)
    rounds_chart.define_method(:table) { |*| raise ArgumentError }
    text = comment(rounds)
    refute_includes text, '### Where the time went'
    assert_includes text, Shaka::TimingsDetails::FOLD
  ensure
    rounds_chart.alias_method(:table, :drawn_table)
  end
end
