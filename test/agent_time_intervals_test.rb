# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'agent_time_fixture'
require 'shaka/publication/timings_details'

# Each wait on a person keeps its start and end, not only the total, so a later chart can place it.
class AgentTimeIntervalsTest < Minitest::Test
  include AgentTimeFixture

  def test_questions_and_gaps_before_a_persons_reply_keep_their_times
    entry = summarize(two_questions_then_a_reply)

    # The two overlapping questions are one wait.
    assert_equal [[[at('10:00:30'), at('10:02:00')]], [[at('10:03:00'), at('10:30:00')]], 90_000, 27 * 60_000],
                 entry.values_at('waits', 'between_turns', 'waiting_ms', 'between_turns_ms')
  end

  def test_a_host_wake_leaves_no_gap_and_a_sub_second_wait_counts_only_in_the_total
    records = [user('10:00:00', 'Go'), tool_use('10:00:00.2', 'q', 'AskUserQuestion'), result('10:00:00.7', 'q'),
               assistant('10:01:00', 'end_turn'), user('10:50:00', '<task-notification>done</task-notification>'),
               assistant('10:51:00', 'end_turn')]

    entry = summarize(records)

    assert_equal [[], [], 500], entry.values_at('waits', 'between_turns', 'waiting_ms')
  end

  # A question still open has no end, so it counts in the total but is not listed with one.
  def test_an_unanswered_question_is_not_listed
    records = [user('10:00:00', 'Go'), in_message(tool_use('10:01:00', 'q', 'AskUserQuestion'), 'm1'),
               in_message(tool_use('10:01:00', 'b', 'Bash', 'ls'), 'm1'), result('10:04:00', 'b')]

    assert_equal [[], 180_000], summarize(records).values_at('waits', 'waiting_ms')
  end

  # A failed question, such as one interrupted when the session ended, has no answer to place.
  def test_a_failed_question_is_not_listed
    failed = result('10:40:00', 'q')
    failed['message']['content'].first['is_error'] = true
    records = [user('10:00:00', 'Go'), tool_use('10:01:00', 'q', 'AskUserQuestion'), failed,
               assistant('10:41:00', 'end_turn')]

    assert_equal [[], 39 * 60_000], summarize(records).values_at('waits', 'waiting_ms')
  end

  def test_only_the_newest_gaps_are_kept_and_the_total_covers_all_of_them
    entry = summarize(replies_every_two_minutes(25))
    kept = entry['between_turns']

    assert_equal [Shaka::AgentTime::MAX_INTERVALS, [at('10:08:30'), at('10:10:00')], [at('10:46:30'), at('10:48:00')],
                  24 * 90_000], [kept.size, kept.first, kept.last, entry['between_turns_ms']]
  end

  # A transcript can hold a record written out of order, so the oldest interval may arrive last.
  def test_the_oldest_interval_is_dropped_whatever_order_it_arrives_in
    times = (1..20).map { |minute| [START + (minute * 60), START + (minute * 60) + 30] } << [START, START + 30]

    kept = Shaka::AgentTime.intervals(times)

    assert_equal [Shaka::AgentTime::MAX_INTERVALS, at('10:01:00')], [kept.size, kept.first.first]
  end

  # A rendering preview may use an older head's renderer, which would put the wait times in the description.
  def test_a_preview_leaves_the_running_sessions_wait_times_out
    timeline = { 'agent_time_current' => summarize(two_questions_then_a_reply) }

    previewed = Shaka::AgentTimeSession.for_preview(timeline, '/head')['agent_time_current']

    assert_equal [nil, 90_000], previewed.values_at('waits', 'waiting_ms')
    assert_same timeline, Shaka::AgentTimeSession.for_preview(timeline, nil)
  end

  def test_a_codex_question_is_listed_when_answered
    records = [codex(at('10:00:00'), 'event_msg', 'type' => 'task_started'),
               codex(at('10:00:10'), 'response_item', 'type' => 'function_call', 'call_id' => 'q',
                                                      'name' => 'request_user_input', 'arguments' => '{}'),
               codex_output('10:01:10', 'q'), codex(at('10:02:00'), 'event_msg', 'type' => 'task_complete')]

    assert_equal [[[at('10:00:10'), at('10:01:10')]], 60_000], summarize(records).values_at('waits', 'waiting_ms')
  end

  private

  def two_questions_then_a_reply
    [user('10:00:00', 'First'), tool_use('10:00:30', 'q1', 'AskUserQuestion'),
     tool_use('10:01:00', 'q2', 'AskUserQuestion'), result('10:01:30', 'q1'), result('10:02:00', 'q2'),
     assistant('10:03:00', 'end_turn'), user('10:30:00', 'Second'), assistant('10:31:00', 'end_turn')]
  end

  def replies_every_two_minutes(count)
    (0...count).flat_map do |index|
      [user(format('10:%02d:00', index * 2), 'Next'), assistant(format('10:%02d:30', index * 2), 'end_turn')]
    end
  end
end

# Antigravity closes a step with no recorded completion at the next checkpoint; that end is inferred.
class AgentTimeAntigravityIntervalsTest < Minitest::Test
  include AntigravityAgentTimeFixture

  def test_only_a_question_with_a_recorded_completion_is_listed
    open = [ag_user(0, '10:00:00'), ag_planner(1, '10:01:00', ag_tool('ask_question')), ag_generic(2, '10:01:00'),
            ag_checkpoint(3, '10:03:00')]

    assert_equal [[], 120_000], summarize_raw(open).values_at('waits', 'waiting_ms')
    assert_equal [[at('10:04:00'), at('10:05:00')]], summarize_raw(antigravity_records)['waits']
  end
end

# Wait times carried from an earlier update, read back and checked.
class AgentTimeIntervalCarryTest < Minitest::Test
  include AgentTimeFixture

  def test_a_fresh_session_reads_back_unchanged_from_the_hidden_line
    entry = summarize(claude_records).merge('id' => 'a' * 16, 'host' => 'Claude Code')

    assert_equal [entry], Shaka::AgentTime.read(body([entry]))
  end

  def test_a_session_recorded_before_intervals_reads_back_without_them
    assert_equal [carried_session], Shaka::AgentTime.read(body([carried_session]))
  end

  def test_malformed_intervals_are_dropped_and_the_session_kept
    good = [at('10:00:00'), at('10:05:00')]
    entry = carried_session.merge('waits' => [*malformed(*good), good], 'between_turns' => 'not a list')

    assert_equal [carried_session.merge('waits' => [good])], Shaka::AgentTime.read(body([entry]))
  end

  # A list whose every pair is malformed is unknown, not empty, so it cannot hide another copy's valid list.
  def test_a_list_with_only_malformed_pairs_is_left_out_and_an_empty_one_kept
    bad = malformed(at('10:00:00'), at('10:05:00')).grep(Array)
    entry = carried_session.merge('waits' => bad, 'between_turns' => [])

    assert_equal [carried_session.merge('between_turns' => [])], Shaka::AgentTime.read(body([entry]))
  end

  # The hidden lines live in the timings comment, so a later update carries the intervals from there.
  def test_intervals_carry_from_the_timings_comment
    entry = carried_session.merge('waits' => [[at('10:00:00'), at('10:05:00')]], 'between_turns' => [])
    comment = "<!-- timeline-steps {\"steps\":[],\"dropped\":0} -->\n#{Shaka::AgentTime.hidden([entry])}"
    pull = same_repository_pull(region('')).merge('shaka_timings_comment' => comment)

    assert_equal [entry], Shaka::AgentTime.attach({}, pull)['agent_time']
  end

  def test_a_carried_list_over_the_cap_keeps_its_newest_intervals_in_order
    stamps = (0...30).map { |minute| [at(format('10:%02d:00', minute)), at(format('10:%02d:30', minute))] }
    entry = carried_session.merge('between_turns' => stamps.reverse)

    kept = Shaka::AgentTime.read(body([entry])).first['between_turns']

    assert_equal stamps.last(Shaka::AgentTime::MAX_INTERVALS), kept
  end

  # A real update writes the running session's intervals into the hidden line and changes no visible text.
  # The timings comment's hidden line carries the wait times; a description that keeps every timing, before the
  # comment exists, keeps only totals, so the wait times never add to the description's size.
  def test_an_update_records_intervals_in_the_comments_hidden_line_only
    updated = updated_timeline
    comment = Shaka::TimingsDetails.new(updated, now: START + 86_400).hidden_parts.join("\n")

    assert_equal [[at('10:04:00'), at('10:05:00')]], Shaka::AgentTime.from_text([comment]).last['waits']
    assert_equal rendered(without_intervals(updated)), rendered(updated)
  end

  # A description written without wait times, with newer totals, keeps those totals and the comment's wait times.
  def test_a_copy_without_wait_times_takes_them_from_the_comment
    entry = carried_session.merge('waits' => [[at('10:00:00'), at('10:05:00')]], 'between_turns' => [])
    newer = carried_session.merge('active_ms' => 5000)
    comment = "<!-- timeline-steps {\"steps\":[],\"dropped\":0} -->\n#{Shaka::AgentTime.hidden([entry])}"
    pull = same_repository_pull(body([newer])).merge('shaka_timings_comment' => comment)

    expected = newer.merge(entry.slice(*Shaka::AgentTime::INTERVALS))
    assert_equal [expected], Shaka::AgentTime.attach({}, pull)['agent_time']
  end

  private

  # Reversed, empty, offset, fractional, impossible-date, one-ended, non-string, and non-list intervals.
  def malformed(from, to)
    [[to, from], [from, from], ['2026-11-08T10:00:00+00:00', to], ['2026-11-08T10:00:00.5Z', to],
     ['2026-02-30T10:00:00Z', to], [from], [from, 1], 'x']
  end

  # The running session's transcript read into a timeline that already carries an older session.
  def updated_timeline
    Dir.mktmpdir do |home|
      write_transcript(home, claude_records)
      env = { 'CLAUDE_CODE_SESSION_ID' => SESSION, 'CLAUDE_CONFIG_DIR' => home }
      pull = same_repository_pull(body([carried_session]))
      timeline = { 'opened' => START, 'labels' => [], 'task_started_at' => START }
      Shaka::AgentTime.attach(Shaka::AgentTimeSession.attach(timeline, pull, env:), pull)
    end
  end

  def without_intervals(timeline)
    sessions = timeline['agent_time'].map { |entry| entry.except(*Shaka::AgentTime::INTERVALS) }
    timeline.merge('agent_time' => sessions)
  end

  # A fixed clock keeps both renderings' open stretch the same.
  def rendered(timeline) = Shaka::TimingsDetails.new(timeline, now: START + 86_400).detail['body']
end
