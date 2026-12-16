# frozen_string_literal: true

require_relative 'github_helper'

module WalkthroughHistoryExamples
  include GitHubHelper

  OLD_SHA = 'b' * 40
  PRIOR = <<~BODY.freeze
    🤖 agent · provider · model · medium

    # Code Walkthrough

    The earlier behavior.

    _Walkthrough for commit `#{OLD_SHA}`. This is a COMMENT, not an approval._
  BODY
  CURRENT_URL = 'https://github.com/owner/repo/pull/42#pullrequestreview-123'

  private

  def review_record(id, body, login: 'ada', state: 'COMMENTED', submitted_at: '2026-09-24T07:00:00Z')
    { 'id' => id, 'node_id' => "PRR_#{id}", 'state' => state, 'body' => body,
      'submitted_at' => submitted_at, 'user' => { 'login' => login } }
  end

  def collapse_responses(source, stored)
    [review_response(body: source), html_response('<details><p>Archived.</p></details>'),
     review_response(body: source), graphql_response, review_response(body: stored), no_notes]
  end

  # The note listing for an earlier walkthrough of this account that left no notes.
  def no_notes = response([])

  def collapsed(body)
    <<~TEXT
      #{Shaka::WalkthroughHistory::MARKER} #{CURRENT_URL}

      <details>
      <summary>Walkthrough for commit `#{OLD_SHA[0, 7]}`</summary>

      #{body.rstrip}

      </details>
    TEXT
  end

  def publish_over(prior, *tail)
    github = client(*publish_responses(snapshot_response), response([prior]), response({ 'login' => 'ada' }), *tail)
    github.walkthrough(head: HEAD, body: WALKTHROUGH)
  end

  def assert_pointer_keeps(sentence)
    mutation = JSON.parse(graphql_call.last)
    assert_equal 'PRR_7', mutation.dig('variables', 'id')
    body = mutation.dig('variables', 'body')
    assert_includes body, "#{Shaka::WalkthroughHistory::MARKER} #{CURRENT_URL}"
    assert_includes body, sentence
    assert_includes body, "Walkthrough for commit `#{OLD_SHA}`"
  end

  def assert_archived_details_keep_markup(body)
    assert_includes body, '<details>kept</details>'
    assert_includes body, "```\n</details>\n```"
  end

  def assert_single_details_points_current
    body = JSON.parse(graphql_call.last).dig('variables', 'body')
    assert_equal 1, body.scan('<details>').size
    assert_includes body, CURRENT_URL
    assert_includes body, 'The earlier behavior.'
  end

  def graphql_response = response({ 'data' => { 'updatePullRequestReview' => { 'pullRequestReview' => {} } } })

  def graphql_call
    @calls.reverse.find { |_argv, stdin| stdin.include?('updatePullRequestReview') }
  end
end

class WalkthroughHistoryTest < Minitest::Test
  include GitHubHelper
  include WalkthroughHistoryExamples

  def test_an_earlier_walkthrough_by_the_author_points_at_the_new_review
    published = publish_over(review_record(7, PRIOR), *collapse_responses(PRIOR, collapsed(PRIOR)))

    assert_equal [7], published.dig('earlier_walkthroughs', 'collapsed')
    assert_empty published.dig('earlier_walkthroughs', 'left_intact')
    assert_pointer_keeps('The earlier behavior.')
  end

  def test_another_authors_walkthrough_stays_intact
    prior = review_record(7, PRIOR, login: 'other')
    github = client(*publish_responses(snapshot_response), response([prior]), response({ 'login' => 'ada' }))
    published = github.walkthrough(head: HEAD, body: WALKTHROUGH)

    assert_equal [7], published.dig('earlier_walkthroughs', 'left_intact')
    assert_empty published.dig('earlier_walkthroughs', 'collapsed')
    refute(@calls.any? { |_argv, stdin| stdin.include?('updatePullRequestReview') })
  end

  def test_an_independent_report_is_not_a_walkthrough
    report = review_record(7, "REVIEWED #{OLD_SHA} BY openai/codex\n")
    github = client(*publish_responses(snapshot_response), response([report]))
    published = github.walkthrough(head: HEAD, body: WALKTHROUGH)

    assert_empty published.dig('earlier_walkthroughs', 'collapsed')
    assert_empty published.dig('earlier_walkthroughs', 'left_intact')
  end

  def test_a_walkthrough_that_quotes_an_attestation_is_still_collapsed
    quoted = PRIOR.sub('The earlier behavior.', "The earlier behavior.\n\nREVIEWED #{OLD_SHA} BY openai/codex")
    published = publish_over(review_record(7, quoted), *collapse_responses(quoted, collapsed(quoted)))

    assert_equal [7], published.dig('earlier_walkthroughs', 'collapsed')
  end

  def test_a_fenced_copy_inside_an_independent_report_stays_intact
    report = "Independent report.\n\n```\n#{PRIOR}```\n"
    github = client(*publish_responses(snapshot_response), response([review_record(7, report)]))
    published = github.walkthrough(head: HEAD, body: WALKTHROUGH)

    assert_empty published.dig('earlier_walkthroughs', 'collapsed')
    assert_empty published.dig('earlier_walkthroughs', 'left_intact')
  end

  def test_a_newer_walkthrough_is_not_treated_as_earlier
    newer = review_record(9, PRIOR, submitted_at: '2026-09-24T09:00:00Z')
    github = client(*publish_responses(snapshot_response), response([newer]))
    published = github.walkthrough(head: HEAD, body: WALKTHROUGH)

    assert_empty published.dig('earlier_walkthroughs', 'collapsed')
  end

  def test_a_human_edit_after_the_listing_is_the_body_that_gets_collapsed
    edited = PRIOR.sub('The earlier behavior.', 'A human edit.')
    publish_over(review_record(7, PRIOR), *collapse_responses(edited, collapsed(edited)))

    assert_includes JSON.parse(graphql_call.last).dig('variables', 'body'), 'A human edit.'
  end

  def test_a_body_that_changes_again_before_the_update_is_not_overwritten
    published = publish_over(review_record(7, PRIOR), review_response(body: PRIOR),
                             html_response('<details><p>Archived.</p></details>'),
                             review_response(body: 'changed'), no_notes)

    assert_empty published.dig('earlier_walkthroughs', 'collapsed')
    assert_includes published.dig('earlier_walkthroughs', 'unavailable').join, 'changed before collapse'
    refute(@calls.any? { |_argv, stdin| stdin.include?('updatePullRequestReview') })
  end

  def test_a_collapsed_walkthrough_without_a_url_is_reported
    damaged = "#{Shaka::WalkthroughHistory::MARKER} \n\n<details>\nkept\n</details>\n"
    published = publish_over(review_record(7, damaged), review_response(body: damaged), no_notes)

    assert_empty published.dig('earlier_walkthroughs', 'collapsed')
    assert_includes published.dig('earlier_walkthroughs', 'unavailable').join, 'Review 7'
  end

  def test_a_walkthrough_that_already_points_at_the_current_review_is_left_alone
    prior = review_record(7, collapsed(PRIOR))
    github = client(*publish_responses(snapshot_response), response([prior]), response({ 'login' => 'ada' }),
                    review_response(body: collapsed(PRIOR)), no_notes)
    published = github.walkthrough(head: HEAD, body: WALKTHROUGH)

    assert_empty published.dig('earlier_walkthroughs', 'collapsed')
    assert_equal(1, @calls.count { |argv, _| argv.include?('markdown') })
  end

  def test_a_superseded_walkthrough_is_retargeted_without_nesting_details
    earlier = collapsed(PRIOR).sub(CURRENT_URL, 'https://github.com/owner/repo/pull/42#pullrequestreview-9')
    publish_over(review_record(7, earlier), *collapse_responses(earlier, collapsed(PRIOR)))

    assert_single_details_points_current
  end

  def test_a_walkthrough_on_a_later_reviews_page_is_collapsed
    page = (1..100).map { |id| review_record(id, 'Approved.', state: 'APPROVED') }
    prior = review_record(101, PRIOR)
    github = client(*publish_responses(snapshot_response), response(page), response([prior]),
                    response({ 'login' => 'ada' }), *collapse_responses(PRIOR, collapsed(PRIOR)))
    published = github.walkthrough(head: HEAD, body: WALKTHROUGH)

    assert_equal [101], published.dig('earlier_walkthroughs', 'collapsed')
  end

  def test_a_failed_collapse_leaves_the_new_walkthrough_published
    github = client(*publish_responses(snapshot_response), response({}, status: 1))
    published = github.walkthrough(head: HEAD, body: WALKTHROUGH)

    assert_equal 'COMMENTED', published['state']
    assert_equal 123, published['id']
    refute_empty published.dig('earlier_walkthroughs', 'unavailable')
  end

  def test_a_readback_mismatch_is_reported_for_that_review_only
    prior = review_record(7, PRIOR)
    github = client(*publish_responses(snapshot_response), response([prior]), response({ 'login' => 'ada' }),
                    *collapse_responses(PRIOR, 'different'))
    published = github.walkthrough(head: HEAD, body: WALKTHROUGH)

    assert_empty published.dig('earlier_walkthroughs', 'collapsed')
    assert_includes published.dig('earlier_walkthroughs', 'unavailable').join, 'Review 7'
  end
end

class WalkthroughHistoryFooterTest < Minitest::Test
  include WalkthroughHistoryExamples

  def test_a_fenced_older_footer_does_not_label_the_summary
    older = 'c' * 40
    quoted = "_Walkthrough for commit `#{older}`. This is a COMMENT, not an approval._"
    fenced = PRIOR.sub("The earlier behavior.\n", "The earlier behavior.\n\n```\n#{quoted}\n```\n")
    publish_over(review_record(7, fenced), *collapse_responses(fenced, collapsed(fenced)))

    body = JSON.parse(graphql_call.last).dig('variables', 'body')
    assert_includes body, "<summary>Walkthrough for commit `#{OLD_SHA[0, 7]}`</summary>"
    refute_includes body, "<summary>Walkthrough for commit `#{older}`</summary>"
  end

  def test_nested_disclosures_and_fenced_examples_keep_their_original_markup
    noisy = PRIOR.sub('The earlier behavior.', "Uses <details>kept</details>.\n\n```\n</details>\n```\n")
    publish_over(review_record(7, noisy), *collapse_responses(noisy, collapsed(noisy)))

    assert_archived_details_keep_markup(JSON.parse(graphql_call.last).dig('variables', 'body'))
  end

  def test_rendered_content_outside_the_archive_leaves_the_prior_review_intact
    noisy = PRIOR.sub('The earlier behavior.', "</details>\nEscaped the archive.")
    published = publish_over(review_record(7, noisy), review_response(body: noisy),
                             html_response('<details></details><p>Escaped the archive.</p>'), no_notes)

    assert_empty published.dig('earlier_walkthroughs', 'collapsed')
    assert_match(/outer details block/, published.dig('earlier_walkthroughs', 'unavailable').join)
    refute(@calls.any? { |_argv, input| input.include?('updatePullRequestReview') })
  end

  def test_archiving_does_not_rewrite_lists_code_fences_or_inline_code
    ["- Step\n    - Substep", "- ```sh\n  # setup\n  bin/validate *\n  ```",
     "```text\n```not-a-close\n**literal**\n```", 'Use `Array<String>` and `*foo*`.',
     "<details open>\n<summary>Evidence</summary>\n\nKept.\n\n</details>"].each do |example|
      source = PRIOR.sub('The earlier behavior.', example)
      publish_over(review_record(7, source), *collapse_responses(source, collapsed(source)))

      assert_includes JSON.parse(graphql_call.last).dig('variables', 'body'), source.rstrip
    end
  end

  def test_a_same_second_walkthrough_with_a_lower_id_is_earlier
    prior = review_record(7, PRIOR, submitted_at: '2026-09-24T08:00:00Z')
    published = publish_over(prior, *collapse_responses(PRIOR, collapsed(PRIOR)))

    assert_equal [7], published.dig('earlier_walkthroughs', 'collapsed')
  end

  def test_a_same_second_walkthrough_with_a_higher_id_stays
    prior = review_record(200, PRIOR, submitted_at: '2026-09-24T08:00:00Z')
    github = client(*publish_responses(snapshot_response), response([prior]))
    published = github.walkthrough(head: HEAD, body: WALKTHROUGH)

    assert_empty published.dig('earlier_walkthroughs', 'collapsed')
  end

  def test_a_preamble_before_a_pasted_walkthrough_is_not_collapsed
    pasted = "Independent report.\n\n#{PRIOR}"
    github = client(*publish_responses(snapshot_response), response([review_record(7, pasted)]))
    published = github.walkthrough(head: HEAD, body: WALKTHROUGH)

    assert_empty published.dig('earlier_walkthroughs', 'collapsed')
    assert_empty published.dig('earlier_walkthroughs', 'left_intact')
  end

  def test_a_review_that_stops_being_a_walkthrough_is_not_rewritten
    published = publish_over(review_record(7, PRIOR), review_response(body: "No longer a walkthrough.\n"), no_notes)

    assert_empty published.dig('earlier_walkthroughs', 'collapsed')
    assert_includes published.dig('earlier_walkthroughs', 'unavailable').join, 'Review 7'
    refute(@calls.any? { |_argv, stdin| stdin.include?('updatePullRequestReview') })
  end
end

class WalkthroughHistoryNotesTest < Minitest::Test
  include WalkthroughHistoryExamples

  NOTE = { 'id' => 55, 'in_reply_to_id' => nil, 'user' => { 'login' => 'ada' },
           'body' => "#{Shaka::Walkthrough::Notes::MARKER}\n🤖 Claude\n\nStart here." }.freeze

  # A nil login stands for a comment whose author GitHub does not name, such as a deleted account.
  def thread_response(*logins, resolved: false)
    authors = logins.each_with_index.map do |login, index|
      { 'fullDatabaseId' => (55 + index).to_s, 'author' => login && { '__typename' => 'User', 'login' => login } }
    end
    thread = { 'id' => 'PRRT_1', 'isResolved' => resolved,
               'comments' => { 'nodes' => authors, 'pageInfo' => { 'hasNextPage' => false } } }
    connection = { 'nodes' => [thread], 'pageInfo' => { 'hasNextPage' => false, 'endCursor' => nil } }
    response({ 'data' => { 'repository' => { 'pullRequest' => { 'reviewThreads' => connection } } } })
  end

  # The thread reread just before a deletion: only this account's note, or a reply after it.
  def alone_response(*logins)
    logins = ['ada'] if logins.empty?
    nodes = logins.map { |login| { 'author' => { 'login' => login } } }
    response({ 'data' => { 'node' => { 'comments' => { 'totalCount' => logins.size, 'nodes' => nodes.first(2) } } } })
  end

  # GitHub answers a deleted comment with 204 and no body.
  def deleted_response = ['', '', STATUS.new(0)]

  def publish_over_noted(*tail, notes: [NOTE])
    prior = review_record(7, collapsed(PRIOR))
    pages = notes.each_slice(100).map { |page| response(page) }
    github = client(*publish_responses(snapshot_response), response([prior]), response({ 'login' => 'ada' }),
                    review_response(body: collapsed(PRIOR)), *pages, *tail)
    github.walkthrough(head: HEAD, body: WALKTHROUGH)
  end

  def deletions = @calls.map(&:first).select { |argv| argv.include?('DELETE') }

  def delete_call(id) = ['gh', 'api', "repos/owner/repo/pulls/comments/#{id}", '-X', 'DELETE', '--include']

  # The newer walkthrough posts its own notes, so an unanswered older copy would read as a duplicate.
  def test_an_earlier_walkthroughs_unanswered_note_is_deleted
    published = publish_over_noted(thread_response('ada'), alone_response, deleted_response)

    assert_equal [55], published.dig('earlier_walkthroughs', 'deleted_notes')
    assert_equal [delete_call(55)], deletions
  end

  # Earlier releases resolved superseded notes, and a resolved thread still shows on the pull request.
  def test_an_already_resolved_unanswered_note_is_deleted
    published = publish_over_noted(thread_response('ada', resolved: true), alone_response, deleted_response)

    assert_equal [55], published.dig('earlier_walkthroughs', 'deleted_notes')
  end

  def test_a_note_past_the_first_page_is_deleted
    notes = Array.new(100) { |index| NOTE.merge('id' => 1000 + index) } << NOTE
    published = publish_over_noted(thread_response('ada'), alone_response, deleted_response, notes:)

    assert_equal [55], published.dig('earlier_walkthroughs', 'deleted_notes')
  end

  # A reply from the publishing account may be the person who owns it, so any reply keeps a note.
  def test_a_note_with_any_reply_is_kept
    [thread_response('ada', 'grace'), thread_response('ada', 'ada')].each do |thread|
      published = publish_over_noted(thread)

      assert_empty published.dig('earlier_walkthroughs', 'deleted_notes')
      assert_empty deletions
    end
  end

  def test_a_note_answered_by_an_unnamed_author_is_kept
    published = publish_over_noted(thread_response('ada', nil))

    assert_empty published.dig('earlier_walkthroughs', 'deleted_notes')
    assert_empty deletions
  end

  # One failed note leaves the others to be deleted.
  def test_a_failed_note_does_not_stop_the_rest
    refused = ['', 'gh: Not Found (HTTP 404)', STATUS.new(1)]
    notes = [NOTE, NOTE.merge('id' => 56), NOTE.merge('id' => 57)]
    published = publish_over_noted(note_threads(3), alone_response, deleted_response, alone_response, refused,
                                   alone_response, deleted_response, notes:)

    assert_equal [55, 57], published.dig('earlier_walkthroughs', 'deleted_notes')
    assert_includes published.dig('earlier_walkthroughs', 'unavailable').join, 'Note 56'
  end

  # A review edited into something else after the listing is no longer a walkthrough, so its notes stay.
  def test_a_review_that_stops_being_a_walkthrough_keeps_its_notes
    prior = review_record(7, collapsed(PRIOR))
    github = client(*publish_responses(snapshot_response), response([prior]), response({ 'login' => 'ada' }),
                    review_response(body: "A standalone report.\n"))
    published = github.walkthrough(head: HEAD, body: WALKTHROUGH)

    assert_empty published.dig('earlier_walkthroughs', 'deleted_notes')
    assert_includes published.dig('earlier_walkthroughs', 'unavailable').join, 'changed before collapse'
    assert_empty deletions
  end

  # A reply can land after the threads were listed; the reread before each deletion keeps that note.
  def test_a_reply_that_arrives_during_deletion_keeps_its_note
    published = publish_over_noted(note_threads(2), alone_response, deleted_response, alone_response('ada', 'grace'),
                                   notes: [NOTE, NOTE.merge('id' => 56)])

    assert_equal [55], published.dig('earlier_walkthroughs', 'deleted_notes')
    assert_equal [delete_call(55)], deletions
  end

  # An edit that lands after the first reread stops the archive update, and the notes wait for a later walkthrough.
  def test_a_review_edited_before_its_archive_update_keeps_its_notes
    published = publish_over(review_record(7, PRIOR), review_response(body: PRIOR),
                             html_response('<details><p>Archived.</p></details>'), review_response(body: 'changed'))

    assert_empty published.dig('earlier_walkthroughs', 'deleted_notes')
    assert_includes published.dig('earlier_walkthroughs', 'unavailable').join, 'changed before collapse'
    assert_empty deletions
  end

  def note_threads(count)
    threads = Array.new(count) { |index| "PRRT_#{index + 1}" }.each_with_index.map do |id, index|
      author = { 'fullDatabaseId' => (55 + index).to_s, 'author' => { '__typename' => 'User', 'login' => 'ada' } }
      { 'id' => id, 'isResolved' => false,
        'comments' => { 'nodes' => [author], 'pageInfo' => { 'hasNextPage' => false } } }
    end
    connection = { 'nodes' => threads, 'pageInfo' => { 'hasNextPage' => false, 'endCursor' => nil } }
    response({ 'data' => { 'repository' => { 'pullRequest' => { 'reviewThreads' => connection } } } })
  end
end
