# frozen_string_literal: true

require_relative 'github_publication_test'
require 'shaka/github/stall_alert'

# Each account keeps one stall alert per pull request, and clears only an alert it posted.
class StallAlertTest < Minitest::Test
  include PublicationFixtures

  MARK = Shaka::Stalls::ALERT_MARK
  CLEARED = "#{Shaka::Stalls::Alert::CLEARED}\nNo longer flagged.".freeze

  def test_a_first_alert_is_posted
    posted = "#{MARK}\nStalled."
    github = client(viewer_response, response([]), html_response('<p>ok</p>'),
                    response({ 'id' => 9, 'body' => posted }))

    assert_equal 9, github.stall_alert(stalled: 'Stalled.', cleared: CLEARED)['id']
    assert_equal ['POST', posted], [sent_method(3), sent_body(3)]
  end

  def test_an_own_alert_is_cleared_in_place
    updated = "#{MARK}\n#{CLEARED}"
    github = client(viewer_response, response([keyed(9, "#{MARK}\nStalled.")]), html_response('<p>ok</p>'),
                    response({ 'id' => 9, 'body' => updated }))
    github.stall_alert(stalled: nil, cleared: CLEARED)

    assert_equal ['PATCH', updated], [sent_method(3), sent_body(3)]
  end

  # Only the cleared marker's reserved position counts, so a marker elsewhere in the body cannot stop a clearance.
  def test_a_quoted_cleared_marker_does_not_stop_a_clearance
    quoted = "#{MARK}\nStalled.\n- State: `#{Shaka::Stalls::Alert::CLEARED}`"
    updated = "#{MARK}\n#{CLEARED}"
    github = client(viewer_response, response([keyed(9, quoted)]), html_response('<p>ok</p>'),
                    response({ 'id' => 9, 'body' => updated }))
    github.stall_alert(stalled: nil, cleared: CLEARED)

    assert_equal ['PATCH', updated], [sent_method(3), sent_body(3)]
  end

  # An edit notifies no one, so a new stall after a cleared alert is a new comment, and later runs use it.
  def test_a_stall_after_a_cleared_alert_is_posted_anew
    posted = "#{MARK}\nStalled again."
    github = client(viewer_response, response([keyed(9, "#{MARK}\n#{CLEARED}")]), html_response('<p>ok</p>'),
                    response({ 'id' => 12, 'body' => posted }))
    github.stall_alert(stalled: 'Stalled again.', cleared: CLEARED)

    assert_equal ['POST', posted], [sent_method(3), sent_body(3)]
  end

  # The earlier stall ended, so its alert is marked cleared before the new stall gets its own comment.
  def test_a_fresh_stall_clears_the_earlier_alert_and_posts_anew
    posted = "#{MARK}\nStalled again."
    cleared = "#{MARK}\n#{CLEARED}"
    github = client(viewer_response, response([keyed(9, "#{MARK}\nStalled.")]), html_response('<p>ok</p>'),
                    response({ 'id' => 9, 'body' => cleared }), html_response('<p>ok</p>'),
                    response({ 'id' => 12, 'body' => posted }))
    github.stall_alert(stalled: 'Stalled again.', cleared: CLEARED, fresh: true)

    assert_equal [['PATCH', cleared], ['POST', posted]],
                 [[sent_method(3), sent_body(3)], [sent_method(5), sent_body(5)]]
  end

  def test_the_newest_own_alert_is_the_one_cleared
    listed = [keyed(9, "#{MARK}\n#{CLEARED}"), keyed(12, "#{MARK}\nStalled again.")]
    github = client(viewer_response, response(listed), html_response('<p>ok</p>'),
                    response({ 'id' => 12, 'body' => "#{MARK}\n#{CLEARED}" }))
    github.stall_alert(stalled: nil, cleared: CLEARED)

    assert_equal 'PATCH', sent_method(3)
    assert_includes @calls[3].join(' '), '/comments/12'
  end

  def test_an_unchanged_alert_is_not_rewritten
    github = client(viewer_response, response([keyed(9, "#{MARK}\nStalled.")]))

    assert_equal 9, github.stall_alert(stalled: 'Stalled.', cleared: CLEARED)['id']
    assert_equal 2, @calls.size
  end

  # A reply posted with `shaka reply --key stall-alert` is not an alert, so posting leaves it alone.
  def test_a_keyed_reply_named_stall_alert_is_not_taken_for_an_alert
    posted = "#{MARK}\nStalled."
    github = client(viewer_response, response([keyed(4, "<!-- shaka:reply:stall-alert -->\nA reply.")]),
                    html_response('<p>ok</p>'), response({ 'id' => 9, 'body' => posted }))
    github.stall_alert(stalled: 'Stalled.', cleared: CLEARED)

    assert_equal ['POST', posted], [sent_method(3), sent_body(3)]
  end

  def test_nothing_is_written_without_an_own_uncleared_alert
    [[], [keyed(5, "#{MARK}\nStalled.", 'someone-else')], [keyed(9, "#{MARK}\n#{CLEARED}")]].each do |listed|
      github = client(viewer_response, response(listed))
      github.stall_alert(stalled: nil, cleared: CLEARED)

      assert_equal 2, @calls.size, listed.inspect
    end
  end
end
