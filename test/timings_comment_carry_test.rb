# frozen_string_literal: true

require_relative 'test_helper'
require 'shaka/publication/agent_time'
require 'shaka/publication/task_timing'
require 'shaka/publication/timeline_steps'
require 'shaka/published_timing'

# An update carries earlier timings from this account's timings comment and from the description, which keeps them
# while the comment cannot be updated and on pull requests published before they moved.
class TimingsCommentCarryTest < Minitest::Test
  REPOSITORY = 'owner/repo'
  NOW = Time.utc(2026, 10, 18, 9)
  START = '2026-10-18T07:00:00Z'
  LATER = '2026-10-18T07:30:00Z'

  # A description that links the comment carries no hidden lines.
  def test_a_linked_description_carries_from_the_comment
    pull = pull(region('Read every timing in the timings comment.'),
                comment: "<!-- shaka:timings -->\r\n#{lines('d' * 16, LATER)}")

    assert_equal ['d' * 16], step_ids(pull)
    assert_equal ['d' * 16], session_ids(pull)
    assert_equal Time.iso8601(LATER), started(pull)
  end

  # After a failed comment edit the description holds the newer timings, so a later update from another machine
  # keeps both: every step, each session's larger totals, and the earliest start.
  def test_timings_left_in_the_description_after_a_failed_edit_are_kept
    pull = failed_edit_pull

    assert_equal ['c' * 16, 'd' * 16], step_ids(pull).sort
    assert_equal({ 'c' * 16 => 9000, 'd' * 16 => 1000 }, session_totals(pull))
    assert_equal Time.iso8601(START), started(pull)
  end

  # The comment kept steps 1-50; a failed edit then left steps 2-51 inline, having dropped step 1, which started in
  # the same second as step 2. Step 1 counts once.
  def test_a_step_both_lines_account_for_is_dropped_once
    steps = (1..51).map { |n| step(hex(n), format('2026-10-18T08:%02d:00Z', [n, 2].max)) }
    pull = pull(region(Shaka::TimelineSteps.hidden(steps.drop(1), 1)), comment: Shaka::TimelineSteps.hidden(steps.first(50)))
    attached = attached_steps(pull)

    assert_equal [50, 1], [attached['steps'].size, attached['dropped_steps']]
  end

  # Ten sessions; a failed edit from session 1 moved it last inline. The next session keeps 1 and drops the oldest, 2.
  def test_the_session_that_updated_inline_keeps_its_place
    ids = (1..10).map { hex(it) }
    pull = pull(region(sessions_line([*ids.drop(1), ids.first], ids.first)), comment: sessions_line(ids))

    assert_equal [*ids.drop(2), ids.first, hex(11)], kept_session_ids(pull, hex(11))
  end

  # A comment posted before the hidden lines moved there carries none of them.
  def test_a_comment_without_the_hidden_lines_leaves_the_description_to_read
    pull = pull(region(lines('c' * 16)), comment: "<!-- shaka:timings -->\n## Timings · 1h")

    assert_equal ['c' * 16], step_ids(pull)
    assert_equal ['c' * 16], session_ids(pull)
    assert_equal Time.iso8601(START), started(pull)
  end

  # A fork's author can edit what it carries, so neither its comment nor its description counts.
  def test_a_fork_carries_nothing_from_its_comment
    pull = pull(region(lines('c' * 16)), comment: lines('d' * 16), head: 'someone/repo')

    assert_empty step_ids(pull)
    assert_empty session_ids(pull)
    assert_nil started(pull)
  end

  # Only the description's own region counts there; the comment is the helper's own, so all of it is read.
  def test_lines_outside_the_description_region_are_not_read
    pull = pull("#{lines('c' * 16)}\n#{region('')}")

    assert_empty step_ids(pull)
    assert_equal ['c' * 16], step_ids(pull.merge('shaka_timings_comment' => lines('c' * 16)))
  end

  # Verification reads the task start from the comment a linked description points to.
  def test_verification_reads_the_start_from_the_linked_comment
    assert_equal Time.iso8601(LATER), verified_start(region(''), lines('d' * 16, LATER))
    assert_equal Time.iso8601(START),
                 verified_start(region(Shaka::TaskTiming.hidden('task_started_at' => Time.iso8601(START))), nil)
  end

  # A rendering preview of an older head loads a TaskTiming that reads only the description.
  def test_verification_with_an_older_preview_renderer_reads_the_description
    Shaka::TaskTiming.singleton_class.alias_method(:kept_carried_from, :carried_from)
    Shaka::TaskTiming.singleton_class.send(:remove_method, :carried_from)
    assert_nil verified_start(region(''), lines('d' * 16, LATER))
  ensure
    Shaka::TaskTiming.singleton_class.alias_method(:carried_from, :kept_carried_from)
  end

  private

  def verified_start(body, comment) = Shaka::PublishedTiming.saved(body, comment, NOW)['task_started_at']

  def lines(id, start = START, active: 1000)
    [Shaka::TimelineSteps.hidden([step(id)]), Shaka::TaskTiming.hidden('task_started_at' => Time.iso8601(start)),
     Shaka::AgentTime.hidden([session(id, active)])].join("\n")
  end

  def session(id, active)
    { 'id' => id, 'host' => 'Codex', 'active_ms' => active, 'model_ms' => 500, 'waiting_ms' => 0,
      'between_turns_ms' => 0, 'tools' => {} }
  end

  # The comment still holds an earlier total for session c; the description holds its newer one.
  def failed_edit_pull
    comment = [Shaka::TimelineSteps.hidden([step('d' * 16)]),
               Shaka::TaskTiming.hidden('task_started_at' => Time.iso8601(LATER)),
               Shaka::AgentTime.hidden([session('d' * 16, 1000), session('c' * 16, 1000)])].join("\n")
    pull(region(lines('c' * 16, START, active: 9000)), comment:)
  end

  def session_totals(pull) = Shaka::AgentTime.attach({}, pull)['agent_time'].to_h { [it['id'], it['active_ms']] }

  def region(text) = "<!-- shaka:begin -->\n#{text}\n<!-- shaka:end -->"

  def pull(body, comment: nil, head: REPOSITORY)
    { 'body' => body, 'shaka_timings_comment' => comment, 'head' => { 'repo' => { 'full_name' => head } },
      'base' => { 'repo' => { 'full_name' => REPOSITORY } } }.compact
  end

  def step_ids(pull) = attached_steps(pull)['steps'].map { it['id'] }

  def hex(number) = format('%016x', number)

  def kept_session_ids(pull, current)
    Shaka::AgentTime.attach({ 'agent_time_current' => session(current, 1000) }, pull)['agent_time'].map { it['id'] }
  end

  # The session named by grown has larger totals than the rest.
  def sessions_line(ids, grown = nil) = Shaka::AgentTime.hidden(ids.map { session(it, it == grown ? 5000 : 1000) })

  def attached_steps(pull)
    github = Struct.new(:repository).new(REPOSITORY)
    Shaka::TimelineSteps.attach({ 'commits' => [] }, github, pull, env: { 'SHAKA_CALL_LOG' => nil })
  end

  def step(id, at = '2026-10-18T08:05:00Z')
    { 'id' => id, 'command' => 'evidence run', 'check' => 'validate', 'at' => at, 'duration_ms' => 60_000, 'exit' => 0 }
  end

  def session_ids(pull) = Shaka::AgentTime.attach({}, pull)['agent_time'].map { it['id'] }

  def started(pull) = Shaka::TaskTiming.attach({ 'opened' => NOW }, {}, pull, now: NOW)['task_started_at']
end
