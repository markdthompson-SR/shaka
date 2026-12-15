# frozen_string_literal: true

require_relative 'stalls_helper'

# The review-thread read keeps every page it got, and tells a full last page from more beyond it.
class StallsReaderTest < Minitest::Test
  include StallsHelper

  Status = Struct.new(:success?)
  OLD = { 'body' => 'Looks fine.', 'created_at' => '2026-12-07T02:00:00Z', 'updated_at' => '2026-12-07T02:00:00Z',
          'author_association' => 'OWNER', 'user' => { 'login' => 'justin808', 'type' => 'User' } }.freeze
  REPLY = OLD.merge('body' => "<!-- shaka:reply:fix-1 -->\nFixed.", 'created_at' => '2026-12-09T01:30:00Z',
                    'updated_at' => '2026-12-09T01:30:00Z').freeze

  # A reply on page one still counts when page two fails, so the PR is not reported stalled.
  def test_a_failed_later_page_keeps_the_pages_already_read
    read = reader(1 => [REPLY] + Array.new(99, OLD), 2 => :fail).with_review_comments(pull)

    assert read['reviewsIncomplete']
    assert_empty numbers(scan([read]))
  end

  def test_exactly_two_thousand_review_comments_is_a_complete_read
    pages = (1..20).to_h { [it, Array.new(100, OLD)] }.merge(21 => [])
    read = reader(pages).with_review_comments(pull)

    assert_nil read['reviewsIncomplete']
    assert_equal 2000, read.dig('comments', 'nodes').size
  end

  def test_more_than_two_thousand_review_comments_is_incomplete
    pages = (1..21).to_h { [it, Array.new(100, OLD)] }

    assert reader(pages).with_review_comments(pull)['reviewsIncomplete']
  end

  # A walkthrough is a review with a body and maybe no inline comments; a recent one counts as activity.
  def test_a_recent_walkthrough_review_counts_as_activity
    walkthrough = { 'body' => "🤖 Claude Code · Anthropic · claude-opus-5-5 · medium\n\nWalkthrough.",
                    'submittedAt' => '2026-12-09T01:30:00Z', 'lastEditedAt' => nil, 'authorAssociation' => 'OWNER',
                    'author' => { '__typename' => 'User', 'login' => 'justin808' } }
    bot = walkthrough.merge('body' => "<!-- shaka:x -->\nBot.", 'author' => { '__typename' => 'Bot', 'login' => 'ci' })

    assert_empty numbers(scan([reviewed(walkthrough)]))
    assert_equal [1528], numbers(scan([reviewed(bot)]))
  end

  # The publisher accepts a walkthrough whose identity line is short, so the check must too.
  def test_a_walkthrough_with_a_short_identity_line_counts
    body = "🤖 Codex\n\n# Code Walkthrough\n\nWhat changed.\n\n" \
           "_Walkthrough for commit `#{'a' * 40}`. This is a COMMENT, not an approval._"
    walkthrough = { 'body' => body, 'submittedAt' => '2026-12-09T01:30:00Z', 'authorAssociation' => 'OWNER',
                    'author' => { '__typename' => 'User', 'login' => 'justin808' } }

    assert_empty numbers(scan([reviewed(walkthrough)]))
  end

  # A review edited while pending can carry an edit time before its submission; the later time counts.
  def test_a_review_submitted_after_an_earlier_edit_counts_from_its_submission
    walkthrough = { 'body' => "🤖 Claude Code · Anthropic · claude-opus-5-5 · medium\n\nWalkthrough.",
                    'submittedAt' => '2026-12-09T01:30:00Z', 'lastEditedAt' => '2026-12-08T09:00:00Z',
                    'authorAssociation' => 'OWNER', 'author' => { '__typename' => 'User', 'login' => 'justin808' } }

    assert_empty numbers(scan([reviewed(walkthrough)]))
  end

  # The walkthrough tests inject reviews, so this pins the production query that supplies them.
  def test_the_pull_request_query_reads_reviews_with_their_overflow_signal
    query = Shaka::Stalls::Reader::PULLS

    assert_match(/reviews\(last: 100\) \{\s*pageInfo \{ hasPreviousPage \}/, query)
    assert_match(/nodes \{ body submittedAt lastEditedAt authorAssociation author/, query)
  end

  # Clearing compares against this account's own alert, so both comment queries must say which comments it wrote.
  def test_the_comment_queries_read_who_wrote_each_comment
    [Shaka::Stalls::Reader::PULLS, Shaka::Stalls::Reader::COMMENTS].each { assert_includes it, 'viewerDidAuthor' }
  end

  # Every inline reply adds a review, so a full window can hide a recent walkthrough.
  def test_more_reviews_than_the_window_leaves_the_stall_uncertain
    read = reader(1 => []).with_review_comments(pull.merge('reviews' => { 'pageInfo' => { 'hasPreviousPage' => true },
                                                                          'nodes' => [] }))

    assert_equal ['comment_history_incomplete'], numbers(scan([read]), 'evidence_incomplete')
  end

  private

  def reviewed(review) = reader(1 => []).with_review_comments(pull.merge('reviews' => { 'nodes' => [review] }))

  # Serves each requested review page from `pages`; :fail answers with an HTTP error.
  def reader(pages)
    runner = lambda do |argv, _input|
      batch = pages.fetch(argv[2][/page=(\d+)\z/, 1].to_i, [])
      batch == :fail ? ['', 'HTTP 502', Status.new(false)] : [JSON.generate(batch), '', Status.new(true)]
    end
    Shaka::Stalls::Reader.new('shakacode/shaka', runner)
  end
end
