# frozen_string_literal: true

require_relative 'finish_check_fixture'

# Bodies and failures FinishCheck meets on real PRs.
class FinishCheckInputsTest < Minitest::Test
  include FinishCheckFixture

  NO_BREAK_SPACE = "\u00A0"
  ZERO_WIDTH_SPACE = "\u200B"

  def test_a_skip_line_or_exemption_passes_even_when_checkpoints_cannot_be_read
    [pull_data(body: 'Shaka: skip — outage'), pull_data(author: 'dependabot[bot]', body: '')].each do |pull|
      github = FakeGitHub.new(pull:, comments: [], fail_comments: true)
      assert_equal 'success', Shaka::FinishCheck.new(github, exempt: EXEMPT).call['state']
    end
  end

  def test_a_body_saved_with_windows_line_endings_still_counts
    # A description that archived its usage carries a second opening marker behind the guard.
    archived = Shaka::Publishing.with_archive_guard(REGION)
    region, = check(comments: [checkpoint], body: archived.gsub("\n", "\r\n"))
    skip, = check(comments: [], body: "Text\r\nShaka: skip — outage\r\nMore")

    assert_equal 'success', region['state']
    assert_equal 'Skipped: outage', skip['description']
  end

  def test_a_long_failure_shortens_the_reason_but_keeps_the_whole_prompt
    url = "https://github.com/#{'o' * 10}/#{'r' * 10}/pull/12345"
    pull = Shaka::FinishCheck::Pull.new(url:, author: 'dev', head: HEAD, same_repository: false, open: true,
                                        body: 'Shaka: skip — please')
    result = Shaka::FinishCheck.decide(pull, attested: { 'head' => HEAD, 'state' => 'not_completed' })

    assert_operator result['description'].length, :<=, 140
    assert result['description'].end_with?("… Run /shaka Finish #{url}"), result['description']
    assert_equal 'Checkpoint not completed and no Shaka description for aaaaaaa. Skip line ignored for ' \
                 "this PR. Run /shaka Finish #{url}", result['detail']
    assert result['description'].start_with?('Checkpoint not completed and no Shaka description')
  end

  def test_a_closed_pr_writes_nothing
    github = FakeGitHub.new(pull: pull_data(state: 'closed', body: ''), comments: [])

    assert_equal 'closed', Shaka::FinishCheck.new(github).call(publish: true)['basis']
    assert_empty github.statuses
  end

  def test_a_url_too_long_for_the_status_falls_back_to_a_short_prompt
    url = "https://github.com/#{'o' * 39}/#{'r' * 100}/pull/1"
    pull = Shaka::FinishCheck::Pull.new(url:, author: 'dev', head: HEAD, same_repository: true, open: true, body: '')
    result = Shaka::FinishCheck.decide(pull, attested: nil)

    assert result['description'].end_with?(' Run /shaka Finish on this PR.'), result['description']
    assert result['detail'].end_with?("Run /shaka Finish #{url}")
  end

  def test_a_failed_pr_read_marks_the_event_head_with_an_error
    github = FakeGitHub.new(pull: nil, comments: [])

    assert_raises(Shaka::Error) { Shaka::FinishCheck.new(github).call(publish: true, head: HEAD) }
    path, fields = github.statuses.fetch(0)
    assert_equal ["repos/owner/repo/statuses/#{HEAD}", 'error'], [path, fields[:state]]
  end

  def test_an_intermediate_url_keeps_every_missing_item_in_the_status
    url = "https://github.com/#{'o' * 25}/#{'r' * 25}/pull/1"
    pull = Shaka::FinishCheck::Pull.new(url:, author: 'dev', head: HEAD, same_repository: true, open: true, body: '')
    result = Shaka::FinishCheck.decide(pull, attested: { 'head' => 'c' * 40, 'state' => 'ready' })

    assert result['description'].start_with?('Stale checkpoint from ccccccc and no Shaka description for aaaaaaa.'),
           result['description']
  end

  def test_one_failed_status_write_is_retried
    github = FakeGitHub.new(pull: pull_data(body: ''), comments: [])
    github.failing_posts = 1

    Shaka::FinishCheck.new(github).call(publish: true)
    assert_equal 'failure', github.statuses.fetch(0).last[:state]
  end

  def test_a_skip_reason_needs_a_visible_character
    [NO_BREAK_SPACE, ZERO_WIDTH_SPACE].each do |space|
      blank, = check(comments: [], body: "Shaka: skip — #{space}")
      assert_equal 'failure', blank['state'], space.inspect
    end
  end

  def test_an_unusable_skip_line_does_not_hide_a_later_valid_one
    result, = check(comments: [], body: "Shaka: skip — ...\nShaka: skip — production outage")

    assert_equal 'Skipped: production outage', result['description']
  end

  def test_a_pr_a_shaka_task_owns_points_to_resuming_it
    wip = "<!-- shaka:begin -->\n<details>\n<summary>WIP Details</summary>\n\n" \
          "| Field | Value |\n| --- | --- |\n\n</details>\n<!-- shaka:end -->"
    result, = check(comments: [], body: wip)

    assert result['description'].end_with?(" Run /shaka #{URL}"), result['description']
  end

  def test_a_skip_line_in_a_comment_or_code_fence_does_not_skip
    ["<!--\nShaka: skip — template example\n-->", "```text\nShaka: skip — documented example\n```",
     "````\n```\nShaka: skip — nested fence\n````",
     "<!--\nx\n--> text <!-- note\nShaka: skip — reopened\n-->",
     "~~~text <!-- example -->\nShaka: skip — in a fence\n~~~"].each do |body|
      result, = check(comments: [], body:)
      assert_equal 'failure', result['state'], body
    end
  end
end
