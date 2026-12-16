# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'open3'
require 'shaka/pull_open'

# shaka pr open runs gh pr create, and opens the same pull request over REST only when GitHub refuses GraphQL.
class PullOpenTest < Minitest::Test
  Status = Struct.new(:exitstatus) do
    def success? = exitstatus.zero?
  end

  URL = 'https://github.com/owner/repo/pull/12'
  REFUSED = "HTTP 403: GitHub GraphQL is not available from Claude Code sessions (https://api.github.com/graphql)\n"
  ARGS = ['owner/repo', '--head', 'topic', '--base', 'main', '--title', 'Add the feature'].freeze

  # Answers each request with the next reply and records it as argv plus the parsed stdin.
  def runner(*replies)
    @calls = []
    lambda do |argv, stdin_data:|
      @calls << [argv, stdin_data.empty? ? nil : JSON.parse(stdin_data)]
      replies.shift || raise('Unexpected request')
    end
  end

  def run_open(*replies, args: ARGS)
    status = nil
    out, err = capture_io { status = Shaka::PullOpen.run(args.dup, runner: runner(*replies)) }
    [status, out.empty? ? nil : JSON.parse(out), err]
  end

  def test_gh_opens_the_pull_request_with_an_empty_body
    status, result, = run_open(["#{URL}\n", '', Status.new(0)])

    assert_equal 0, status
    assert_equal({ 'repository' => 'owner/repo', 'number' => 12, 'url' => URL, 'openedOver' => 'graphql' }, result)
    assert_equal ['gh', 'pr', 'create', '--repo', 'owner/repo', '--head', 'topic', '--base', 'main',
                  '--title', 'Add the feature', '--body', ''], @calls.first.first
    assert_equal 1, @calls.size
  end

  def test_a_graphql_refusal_opens_the_same_pull_request_over_rest
    status, result, = run_open(['', REFUSED, Status.new(1)], [JSON.generate('html_url' => URL), '', Status.new(0)])

    assert_equal 0, status
    assert_equal 'rest', result['openedOver']
    assert_equal 12, result['number']
    argv, fields = @calls.last
    assert_equal %w[gh api repos/owner/repo/pulls --method POST --input -], argv
    assert_equal({ 'title' => 'Add the feature', 'head' => 'topic', 'base' => 'main', 'body' => '', 'draft' => false },
                 fields)
  end

  def test_a_draft_stays_a_draft_on_either_route
    run_open(['', REFUSED, Status.new(1)], [JSON.generate('html_url' => URL), '', Status.new(0)],
             args: ARGS + ['--draft'])

    assert_includes @calls.first.first, '--draft'
    assert(@calls.last.last['draft'])
  end

  def test_another_gh_failure_is_reported_without_trying_rest
    status, _, err = run_open(['', "pull request create failed: already exists (HTTP 422)\n", Status.new(1)])

    assert_equal 1, status
    assert_includes err, 'gh pr create failed (exit 1): pull request create failed: already exists (HTTP 422)'
    assert_equal 1, @calls.size
  end

  def test_a_failed_rest_request_says_to_check_for_the_pull_request
    _, _, err = run_open(['', REFUSED, Status.new(1)], ['', "gh: Server Error (HTTP 502)\n", Status.new(1)])

    assert_includes err, 'gh: Server Error (HTTP 502) Check whether it exists before retrying'
  end

  def test_a_rest_reply_without_the_pull_request_url_says_to_check_before_retrying
    _, _, err = run_open(['', REFUSED, Status.new(1)], ['{}', '', Status.new(0)])

    assert_includes err, "did not report the new pull request's URL; check owner/repo before retrying"
  end

  def test_a_pull_request_on_the_host_gh_chose_is_accepted
    _, result, = run_open(["https://github.example.com/owner/repo/pull/3\n", '', Status.new(0)])

    assert_equal 3, result['number']
  end

  def test_a_url_for_another_repository_is_refused
    status, _, err = run_open(["https://github.com/other/repo/pull/12\n", '', Status.new(0)])

    assert_equal 1, status
    assert_includes err, "did not report the new pull request's URL"
  end

  def test_missing_arguments_are_refused_before_contacting_github
    [%w[owner/repo --head topic --base main], %w[--head topic --base main --title T],
     %w[owner/repo extra --head topic --base main --title T]].each do |args|
      status, _, err = run_open(args:)
      assert_equal 1, status, args.inspect
      assert_match(/Expected/, err)
    end
    assert_empty @calls
  end

  def test_the_helper_dispatches_pr_open
    output, status = Open3.capture2e(*SHAKA_COMMAND, 'pr', 'open', '--help', chdir: File.expand_path('..', __dir__))

    assert_predicate status, :success?, output
    assert_includes output, Shaka::PullOpen::USAGE
  end
end
