# frozen_string_literal: true

require_relative 'stalls_helper'

# `shaka stalls` reads every page of open PRs and every comment of the PRs it judges.
class StallsCommandTest < Minitest::Test
  include StallsHelper

  Status = Struct.new(:success?)

  # A fork is skipped, so a failed read of its older comments cannot cost the report.
  def test_the_reader_does_not_page_a_forks_comments
    fork = pull(number: 13, cross_repository: true)
    fork['comments']['pageInfo'] = { 'hasPreviousPage' => true, 'startCursor' => 'p1' }
    runner = queued_runner([{ 'repository' => { 'pullRequests' => page([fork, pull]) } }])
    out, = capture_io { assert_equal 0, Shaka::Stalls::Command.run(%w[shakacode/shaka], runner:, now: NOW) }

    assert_equal([1528], JSON.parse(out).fetch('stalled').map { it['number'] })
  end

  # An agent comment edited recently can sit behind 100 newer comments; the reader fetches them all.
  def test_the_command_reads_older_comments_before_judging
    agent = comment("<!-- shaka:usage-journal:v2 -->\nUpdated.", '2026-12-07T02:00:00Z')
    agent['lastEditedAt'] = '2026-12-09T01:30:00Z'
    newest = pull(comments: [comment('Ordinary.', '2026-12-09T02:00:00Z')])
    newest['comments']['pageInfo'] = { 'hasPreviousPage' => true, 'startCursor' => 'p1' }
    older = { 'pageInfo' => { 'hasPreviousPage' => false }, 'nodes' => [agent] }
    runner = queued_runner([{ 'repository' => { 'pullRequests' => page([newest]) } },
                            { 'repository' => { 'pullRequest' => { 'comments' => older } } }])
    permissions = ->(*) { { 'justin808' => 'write' } }
    out, = capture_io { Shaka::Stalls::Command.run(%w[shakacode/shaka], runner:, now: NOW, permissions:) }

    assert_empty JSON.parse(out).fetch('stalled')
  end

  # One PR's failed history read marks that PR incomplete instead of costing every other PR its report.
  def test_a_failed_history_read_is_isolated_to_its_pull_request
    busy = pull(number: 5)
    busy['comments']['pageInfo'] = { 'hasPreviousPage' => true, 'startCursor' => 'p1' }
    out, = capture_io { assert_equal 0, Shaka::Stalls::Command.run(%w[shakacode/shaka], runner: failing_after(busy), now: NOW) }

    assert_equal([[5, 'comment_history_incomplete'], [1528, nil]],
                 JSON.parse(out).fetch('stalled').map { it.values_at('number', 'evidence_incomplete') })
  end

  # Agents answer inline review with replies in review threads, which a separate API returns.
  def test_a_review_thread_reply_counts_as_activity
    reply = { 'body' => "<!-- shaka:reply:fix-1 -->\nFixed.", 'created_at' => '2026-12-09T01:30:00Z',
              'updated_at' => '2026-12-09T01:30:00Z', 'author_association' => 'OWNER',
              'user' => { 'login' => 'justin808', 'type' => 'User' } }
    runner = queued_runner([{ 'repository' => { 'pullRequests' => page([pull]) } }], reviews: [reply])
    permissions = ->(*) { { 'justin808' => 'write' } }
    out, = capture_io { Shaka::Stalls::Command.run(%w[shakacode/shaka], runner:, now: NOW, permissions:) }

    assert_empty JSON.parse(out).fetch('stalled')
  end

  # An unreadable review thread may hide the agent's reply, so the stall is listed as uncertain.
  def test_a_failed_review_read_leaves_the_stall_uncertain
    listed = queued_runner([{ 'repository' => { 'pullRequests' => page([pull]) } }])
    failed = ['', 'HTTP 502', Status.new(false)]
    runner = ->(argv, input) { argv[2].start_with?('repos/') ? failed : listed.call(argv, input) }
    out, = capture_io { Shaka::Stalls::Command.run(%w[shakacode/shaka], runner:, now: NOW) }

    assert_equal(['comment_history_incomplete'], JSON.parse(out).fetch('stalled').map { it['evidence_incomplete'] })
  end

  # A lookup that fails, such as one past the writer check's confirmation cap, must not stop the scan.
  def test_a_failed_permission_lookup_leaves_commenters_unverified
    failing = Struct.new(:github) do
      def permissions(*) = raise(Shaka::Error, 'Repository writer evidence exceeds 100 confirmations.')
    end
    agent = pull(comments: [comment("<!-- shaka:reply:x -->\nWorking.", '2026-12-09T01:30:00Z')])
    result = Shaka::Stalls::Command.repository_permissions('shakacode/shaka', [agent], writers: failing)

    assert_equal({ 'justin808' => 'unavailable' }, result)
  end

  def test_the_command_reads_every_page_and_prints_the_stalled_pull_requests
    cursors = []
    runner = paged_runner([page([pull(number: 1)], next_cursor: 'c1'), page([pull(number: 2)])], cursors)
    out, = capture_io { assert_equal 0, Shaka::Stalls::Command.run(%w[shakacode/shaka], runner:, now: NOW) }

    assert_equal [nil, 'c1'], cursors
    assert_equal([1, 2], JSON.parse(out).fetch('stalled').map { it['number'] })
  end

  # A repository-wide scan is logged against the repository, not against whichever PR a client named.
  def test_the_call_log_names_the_repository_and_no_pull_request
    Shaka::CallLog.tags.clear
    Shaka::CallLog.first_tag(number: 7)
    runner = queued_runner([{ 'repository' => { 'pullRequests' => page([pull]) } }])
    capture_io { Shaka::Stalls::Command.run(%w[shakacode/shaka], runner:, now: NOW) }

    assert_equal({ 'repository' => 'shakacode/shaka' }, Shaka::CallLog.tags)
  ensure
    Shaka::CallLog.tags.clear
  end

  private

  # Lists `busy` and #1528, then fails every older-comment read.
  def failing_after(busy)
    listed = queued_runner([{ 'repository' => { 'pullRequests' => page([busy, pull]) } }])
    calls = 0
    with_reviews(->(*args) { (calls += 1) == 1 ? listed.call(*args) : ['', 'HTTP 502', Status.new(false)] })
  end

  def queued_runner(responses, reviews: [])
    with_reviews(->(*) { [JSON.generate('data' => responses.shift), '', Status.new(true)] }, reviews)
  end

  def paged_runner(pages, cursors)
    with_reviews(lambda do |_argv, input|
      cursors << JSON.parse(input).dig('variables', 'after')
      [JSON.generate('data' => { 'repository' => { 'pullRequests' => pages.shift } }), '', Status.new(true)]
    end)
  end

  # Answers each review-comment read with one page of `reviews`, and passes GraphQL calls to `runner`.
  def with_reviews(runner, reviews = [])
    lambda do |argv, input|
      next runner.call(argv, input) unless argv[2].start_with?('repos/')

      [JSON.generate(reviews), '', Status.new(true)]
    end
  end

  def page(nodes, next_cursor: nil)
    { 'pageInfo' => { 'hasNextPage' => !next_cursor.nil?, 'endCursor' => next_cursor }, 'nodes' => nodes }
  end
end
