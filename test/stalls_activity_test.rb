# frozen_string_literal: true

require_relative 'stalls_helper'

# What counts as agent activity, and when activity the scan cannot attribute leaves a stall uncertain.
class StallsActivityTest < Minitest::Test
  include StallsHelper

  def test_an_agent_comment_counts_as_activity
    assert_empty numbers(scan([pull(comments: [takeover])]))
  end

  # Anyone can open a comment with a Shaka marker; only accounts with write access post as the agent.
  def test_a_marked_comment_from_an_outside_account_does_not_count
    %w[CONTRIBUTOR NONE].each do |association|
      assert_equal [1528], numbers(scan([pull(comments: [takeover(association)])])), association
    end
  end

  # The association only stands in when no permission was read: a writer it misses still counts.
  def test_the_permission_lookup_decides_over_the_association
    outside = pull(comments: [takeover('CONTRIBUTOR')])

    assert_empty numbers(scan([outside], permissions: { 'justin808' => 'write' }))
    assert_equal [1528], numbers(scan([outside], permissions: { 'justin808' => 'none' }))
  end

  # Outside logins go in their own lookup, so its failure leaves the members' answers intact.
  def test_outside_logins_are_looked_up_apart_from_members
    writers = Struct.new(:github) do
      def permissions(logins) = logins == ['justin808'] ? { 'justin808' => 'write' } : raise(Shaka::Error, 'cap')
    end
    outside = comment("<!-- shaka:reply:y -->\nHi.", '2026-12-09T01:00:00Z', login: 'visitor', association: 'NONE')
    agent = pull(comments: [comment("<!-- shaka:reply:x -->\nWorking.", '2026-12-09T01:30:00Z'), outside])
    result = Shaka::Stalls::Command.repository_permissions('shakacode/shaka', [agent], writers:)

    assert_equal({ 'justin808' => 'write', 'visitor' => 'unavailable' }, result)
  end

  # A comment with no author cannot be looked up, so it is not activity and leaves the stall certain.
  def test_an_authorless_comment_leaves_the_stall_certain
    result = scan([pull(comments: [takeover.merge('author' => nil)])], permissions: {})

    assert_equal [[1528], [nil]], [numbers(result), numbers(result, 'evidence_incomplete')]
  end

  # GitHub can label a writer CONTRIBUTOR, so an outside login's unread permission withholds the alert too.
  def test_an_unread_outside_permission_leaves_the_stall_uncertain
    result = scan([pull(comments: [takeover('CONTRIBUTOR')])], permissions: { 'justin808' => 'unavailable' })

    assert_equal ['permission_unavailable'], numbers(result, 'evidence_incomplete')
  end

  def test_an_incomplete_marker_from_a_maintainer_does_not_count
    note = comment("<!-- shaka: is this marker broken?\nAsking.", '2026-12-09T01:30:00Z')

    assert_equal [1528], numbers(scan([pull(comments: [note])]))
  end

  def test_a_bot_comment_without_a_bot_login_does_not_count
    bot = comment("<!-- shaka:reply:x -->\nBusy.", '2026-12-09T01:30:00Z', login: 'summary-app', type: 'Bot')

    assert_equal [1528], numbers(scan([pull(comments: [bot])]))
  end

  def test_another_tools_marker_from_a_maintainer_does_not_count
    note = comment("<!-- release:notes -->\nShipping soon.", '2026-12-09T01:30:00Z')

    assert_equal [1528], numbers(scan([pull(comments: [note])]))
  end

  def test_a_member_without_write_access_does_not_count
    read_only = scan([pull(comments: [takeover])], permissions: { 'justin808' => 'read' })

    assert_equal([[1528, nil]], read_only.fetch('stalled').map { it.values_at('number', 'evidence_incomplete') })
    assert_empty numbers(scan([pull(comments: [takeover])], permissions: { 'justin808' => 'write' }))
  end

  def test_a_bot_editing_the_description_does_not_reset_the_clock
    result = scan([pull(edited: '2026-12-09T02:00:00Z', editor: 'Bot')])

    assert_equal ['bot_edited_description'], numbers(result, 'evidence_incomplete')
  end

  # The agent's hidden edit came before the bot's, so a bot edit past the threshold still proves the stall.
  def test_an_old_bot_edit_leaves_the_stall_certain
    result = scan([pull(edited: '2026-12-08T10:00:00Z', editor: 'Bot')])

    assert_equal [nil], numbers(result, 'evidence_incomplete')
  end

  # An unreadable permission may hide the agent's own comment, so the stall is listed without certainty.
  def test_an_unverified_commenter_leaves_the_stall_uncertain
    result = scan([pull(comments: [takeover])], permissions: { 'justin808' => 'unavailable' })

    assert_equal ['permission_unavailable'], numbers(result, 'evidence_incomplete')
  end

  # The reason names the hidden activity that kept the stall uncertain, not an older one.
  def test_the_latest_hidden_activity_names_the_reason
    result = scan([pull(edited: '2026-12-08T21:15:00Z', editor: 'Bot', comments: [takeover])],
                  permissions: { 'justin808' => 'unavailable' })

    assert_equal ['permission_unavailable'], numbers(result, 'evidence_incomplete')
  end

  def test_the_alert_comment_itself_does_not_clear_the_stall
    assert_equal [1528], numbers(scan([pull(comments: [alert_comment('Stalled.', '2026-12-09T02:00:00Z')])]))
  end

  def test_a_recent_commit_counts_as_activity
    assert_empty numbers(scan([pull(committed: '2026-12-09T01:00:00Z')]))
  end

  private

  def takeover(association = 'OWNER')
    comment("<!-- shaka:reply:takeover-3c69 -->\n🤖 Codex · OpenAI · gpt · medium\n\nTook over.",
            '2026-12-09T01:30:00Z', association:)
  end
end
