# frozen_string_literal: true

require_relative 'test_helper'
require 'time'
require 'shaka/publication/timings_details'
require 'shaka/publication/links'

# The description's Time line splits the pull request's time by what it waited on.
class TimeSplitTest < Minitest::Test
  OPENED = Time.utc(2026, 10, 18, 8, 0)
  URL = 'https://github.com/owner/repo/pull/1#issuecomment-5'

  def at(minutes) = OPENED + (minutes * 60)
  def step(minute, minutes) = { 'at' => at(minute).iso8601, 'duration_ms' => minutes * 60_000 }

  def details(steps: [], waiting_ms: nil, labels: [], between_turns_ms: nil)
    timeline = { 'opened' => OPENED, 'merged' => at(100), 'labels' => labels, 'steps' => steps,
                 'agent_time' => [{ 'waiting_ms' => waiting_ms, 'between_turns_ms' => between_turns_ms }.compact] }
    Shaka::TimingsDetails.new(timeline)
  end

  def test_overlapping_checks_count_once_and_the_rest_is_the_agent
    line = details(steps: [step(10, 30), step(20, 30), step(90, 20)]).time_line(URL)
    assert_equal '**Time:** 1h 40m. Local checks 50%. Waiting on a person <1%. Agent ~50%. ' \
                 "[Timings](#{URL})", line
  end

  def test_answers_the_sessions_waited_for_are_an_estimate_beside_labelled_waits
    labels = [{ 'name' => 'awaiting-answer', 'added' => true, 'at' => at(60) },
              { 'name' => 'awaiting-answer', 'added' => false, 'at' => at(70) }]
    line = details(waiting_ms: 20 * 60_000, labels:).time_line
    assert_includes line, 'Waiting on a person ~30m (30%). Agent ~1h 10m (70%).'
    refute_includes line, '[Timings]'
  end

  def test_reported_waits_never_push_the_agent_below_zero
    line = details(steps: [step(0, 60)], waiting_ms: 600 * 60_000).time_line
    assert_includes line, 'Local checks 1h 0m (60%). Waiting on a person ~40m (40%). Agent <1m (<1%).'
  end

  def test_a_check_during_a_labelled_wait_counts_once_as_checks
    labels = [{ 'name' => 'awaiting-answer', 'added' => true, 'at' => at(10) },
              { 'name' => 'awaiting-answer', 'added' => false, 'at' => at(40) }]
    line = details(steps: [step(20, 20)], labels:).time_line
    assert_includes line, 'Local checks 20m (20%). Waiting on a person 10m (10%). Agent ~1h 10m (70%).'
  end

  def test_only_the_helpers_timeline_can_link_the_comment
    supplied = { 'summary' => 'x', 'timings_comment' => URL }
    assert_equal({ 'summary' => 'x' }, Shaka::TimingsDetails.linked(supplied, {}))
    assert_equal URL, Shaka::TimingsDetails.linked({}, { 'timings_comment' => URL })['timings_comment']
  end

  def test_the_description_and_comment_share_one_rendering_moment
    timeline = { 'opened' => OPENED, 'labels' => [], 'rendered_at' => at(59) }
    assert_equal 'Timings · 59m between checkpoints', Shaka::TimingsDetails.new(timeline).summary
  end

  def test_replies_between_turns_count_as_waiting_on_a_person
    line = details(between_turns_ms: 30 * 60_000).time_line
    assert_includes line, 'Waiting on a person ~30m (30%).'
  end

  def test_a_short_estimated_wait_stays_marked_as_an_estimate
    line = details(waiting_ms: 10_000, labels: []).time_line
    assert_includes line, 'Waiting on a person <1m (<1%).'
    short = Shaka::TimingsDetails::TimeSplit.part('Waiting on a person', 30.0, '~', 120.0, false)
    assert_equal 'Waiting on a person <1m (~25%).', short
    long = Shaka::TimingsDetails::TimeSplit.part('Waiting on a person', 120.0, '~', 86_400.0, false)
    assert_equal 'Waiting on a person ~2m (<1%).', long
  end

  def test_an_unavailable_timeline_has_no_time_line_and_no_comment
    assert_nil Shaka::TimingsDetails.new({ 'unavailable' => 'x' }).time_line(URL)
    assert_nil Shaka::TimingsDetails.comment({ 'unavailable' => 'x' })
  end

  def test_the_header_link_accepts_only_a_pull_request_comment
    assert_includes Shaka::PublicationLinks.links({ 'timings_comment' => URL, 'deployment' => 'none' }, nil),
                    "[Timings](#{URL})"
    supplied = { 'timings_comment' => 'https://x.test', 'deployment' => 'none' }
    error = assert_raises(Shaka::Error) { Shaka::PublicationLinks.links(supplied, nil) }
    assert_includes error.message, 'timings_comment'
  end

  def test_a_label_dated_after_the_render_covers_no_time
    labels = [{ 'name' => 'awaiting-answer', 'added' => true, 'at' => at(60) }]
    timeline = { 'opened' => OPENED, 'labels' => labels, 'steps' => [], 'agent_time' => [] }
    line = Shaka::TimingsDetails.new(timeline, now: at(50)).time_line
    assert_includes line, '**Time:** 50m. Local checks <1m (<1%). Waiting on a person <1m (<1%). Agent ~50m (100%).'
  end
end
