# frozen_string_literal: true

require_relative 'stalls_helper'

# With --post, a confirmed stall gets alert text, and an alert clears only on newer activity or a recorded wait.
class StallsPostTest < Minitest::Test
  include StallsHelper

  def test_the_poster_gets_alert_text_for_a_stalled_pull_request
    (number, alert, cleared), = posts([pull])

    assert_equal 1528, number
    assert_includes alert, 'WIP Details lists unfinished work'
    assert_includes alert, LAST_EDIT
    assert_includes cleared, 'the stall reported here ended'
  end

  # Whoever last edited the description cannot put words into a comment posted under the caller's account.
  def test_the_alert_quotes_no_free_text_from_wip_details
    (_, alert), = posts([pull])

    %w[unfinished_work state next_action].each { refute_includes alert, RUNNING[it] }
  end

  # Newer activity or a recorded wait sends a PR with this account's alert to the poster with no alert, to clear it.
  def test_a_pull_request_showing_an_alert_marker_reaches_the_poster_to_clear_it
    recovered = pull(number: 9, committed: '2026-12-09T01:00:00Z', comments: marker)
    waiting = pull(number: 10, wip: RUNNING.merge('stopped_because' => 'awaiting merge approval'), comments: marker)

    assert_equal([[9, nil], [10, nil]], posts([recovered, waiting]).map { it.first(2) })
  end

  # An inconclusive scan, or a stop the check cannot read, neither posts a new alert nor clears an earlier one.
  def test_an_uncertain_stall_leaves_an_earlier_alert_untouched
    uncertain = pull(edited: '2026-12-09T02:00:00Z', editor: 'Bot', comments: marker)
    unread = pull(comments: marker).merge('commentsIncomplete' => true)
    unknown_stop = pull(number: 11, wip: RUNNING.merge('stopped_because' => 'deferred'), comments: marker)

    assert_empty posts([uncertain, unread, unknown_stop])
  end

  # A failed parse cannot tell a removed note from a damaged one, so neither clears an alert.
  def test_a_missing_or_unreadable_note_leaves_an_earlier_alert_untouched
    damaged = HandoffFixtures.description(RUNNING).sub('<summary>WIP Details', "<summary>WIP\nDetails")
    pulls = ['Plain body.', damaged].map { pull(body: it, comments: marker) }

    assert_empty posts(pulls + [pull(cross_repository: true, comments: marker)])
  end

  def test_pull_requests_with_nothing_to_write_get_no_post
    assert_empty posts([pull(cross_repository: true), pull(body: 'Plain body.'),
                        pull(committed: '2026-12-09T01:00:00Z'), pull(edited: '2026-12-09T02:00:00Z', editor: 'Bot')])
  end

  # An unread page may hold this account's alert. A wait lets the poster's own listing clear it; activity cannot,
  # because the alert's time is unknown.
  def test_an_incomplete_history_reaches_the_poster_only_on_a_wait
    waiting = pull(wip: RUNNING.merge('stopped_because' => 'paused')).merge('commentsIncomplete' => true)
    active = pull(number: 9, committed: '2026-12-09T01:00:00Z').merge('commentsIncomplete' => true)

    assert_equal([[1528, nil]], posts([waiting, active]).map { it.first(2) })
  end

  # A visible alert's own time still decides, even when an older page went unread.
  def test_a_visible_alert_clears_on_newer_activity_despite_an_unread_page
    active = pull(committed: '2026-12-09T01:00:00Z', comments: marker).merge('commentsIncomplete' => true)

    assert_equal([[1528, nil]], posts([active]).map { it.first(2) })
  end

  # Only activity after the alert clears it: a higher threshold, or checks going pending, is not recovery.
  def test_a_higher_threshold_alone_does_not_clear_an_alert
    posted = []
    scan([pull(comments: marker)], quiet_hours: 48, poster: ->(*args) { posted << args })
    pending = pull(edited: '2026-12-08T23:15:00Z', checks: 'PENDING',
                   comments: [alert_comment('Stalled.', '2026-12-09T01:30:00Z')])

    assert_empty posted + posts([pending])
  end

  def test_a_cleared_alert_sends_no_post
    cleared = alert_comment("#{Shaka::Stalls::Alert::CLEARED}\nNot flagged.", '2026-12-08T12:00:00Z')

    assert_empty posts([pull(committed: '2026-12-09T01:00:00Z', comments: [cleared])])
  end

  # Activity after the alert, then a new silence, is a second stall: the poster is told to post it anew.
  def test_a_stall_after_activity_since_the_alert_is_fresh
    again = pull(edited: '2026-12-08T14:00:00Z', comments: marker)
    unchanged = pull(number: 9, comments: marker)

    assert_equal([[1528, true], [9, false]], posts([again, unchanged]).map { [it[0], it[3]] })
  end

  # Only the caller's own alert sets its time, whatever the caller's role, so another marker cannot hold it.
  def test_only_the_callers_own_alert_decides_clearing
    own = [alert_comment('Stalled.', '2026-12-08T12:00:00Z', login: 'visitor', association: 'CONTRIBUTOR')]
    other = comment("#{Shaka::Stalls::ALERT_MARK}\nSpoof.", '2026-12-09T01:30:00Z', login: 'someone',
                                                                                    association: 'NONE')
    recovered = pull(committed: '2026-12-09T01:00:00Z', comments: own + [other])

    assert_equal([[1528, nil]], posts([recovered]).map { it.first(2) })
  end

  # Alerts are conversation comments, so an unread review thread cannot hide one and needs no clearance lookup.
  def test_an_unread_review_thread_alone_sends_no_post
    active = pull(committed: '2026-12-09T01:00:00Z').merge('reviewsIncomplete' => true)

    assert_empty posts([active])
  end

  # The publisher looks only in the conversation, so a marker quoted in a review thread sends no lookup.
  def test_a_marker_in_a_review_thread_sends_no_post
    quoted = alert_comment('Quoted.', '2026-12-08T12:00:00Z').merge('outsideConversation' => true)

    assert_empty posts([pull(committed: '2026-12-09T01:00:00Z', comments: [quoted])])
  end

  def test_the_alert_text_is_the_same_on_a_later_run
    first, = posts([pull])
    later, = posts([pull], now: NOW + 3600)

    assert_equal first[1], later[1]
  end

  def test_a_failed_post_is_reported_and_the_rest_still_post
    posted = []
    poster = lambda do |number, *|
      raise Shaka::Error, "busy\nretry" if number == 1

      posted << number
    end
    result = scan([pull(number: 1), pull(number: 2)], poster:)

    assert_equal [2], posted
    assert_equal [{ 'number' => 1, 'error' => 'busy retry' }], result.fetch('post_errors')
  end
end
