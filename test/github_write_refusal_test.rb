# frozen_string_literal: true

require_relative 'github_helper'

# A token that cannot write, such as an app installation token without pull request access,
# gets 403 from GitHub. The failure should say which permission to grant instead of only
# that `gh` failed. GitHub names it in the X-Accepted-GitHub-Permissions response header.
class GitHubWriteRefusalTest < Minitest::Test
  include GitHubHelper

  # Headers as GITHUB_TOKEN with read-only issues received them in a probe run on 2026-12-03.
  REFUSED = "HTTP/2.0 403 Forbidden\r\nContent-Type: application/json; charset=utf-8\r\n" \
            "X-Accepted-Github-Permissions: issues=write; pull_requests=write\r\n\r\n" \
            '{"message":"Resource not accessible by integration","status":"403"}'

  # gh prints the permission header only when asked for headers, so this fixture does the same.
  def test_a_refused_write_names_the_permissions_github_accepts
    error = assert_raises(Shaka::Error) { refusing.api('repos/owner/repo/issues/42/comments', method: 'POST') }
    assert_equal 403, error.http_status
    assert_includes error.message, 'issues=write; pull_requests=write'
  end

  # A note deletion answers 204 with no body, so it reads gh's raw output.
  def test_a_refused_note_deletion_names_the_permissions
    error = assert_raises(Shaka::Error) { refusing.delete_comment(55) }
    assert_includes error.message, 'issues=write; pull_requests=write'
  end

  def refusing
    runner = lambda do |argv, **|
      [argv.include?('--include') ? REFUSED : '{}', 'gh: Resource not accessible by integration (HTTP 403)',
       STATUS.new(1)]
    end
    Shaka::GitHub.new('owner/repo', 42, runner:)
  end

  def test_a_write_reads_the_body_after_the_response_headers
    ok = "HTTP/2.0 201 Created\r\nContent-Type: application/json\r\n\r\n{\"id\":7}"
    github = client([ok, '', STATUS.new(0)])

    assert_equal({ 'id' => 7 }, github.api('repos/owner/repo/issues/42/comments', method: 'POST'))
    assert_includes @calls.first.first, '--include'
  end

  # Reads keep their plain output, and GraphQL answers errors in the body rather than in headers.
  def test_reads_and_graphql_do_not_ask_for_headers
    github = client(response({}), response({ 'data' => {} }))

    github.api('repos/owner/repo')
    github.graphql('query { viewer { login } }')
    @calls.map(&:first).each { |argv| refute_includes argv, '--include' }
  end

  def test_a_refusal_without_the_header_keeps_the_plain_failure
    refused = "HTTP/2.0 403 Forbidden\r\nContent-Type: application/json\r\n\r\n{}"
    github = client([refused, 'gh: Must have admin rights (HTTP 403)', STATUS.new(1)])

    error = assert_raises(Shaka::Error) { github.api('repos/owner/repo/pulls/42', method: 'PATCH') }
    assert_equal 'gh api repos/owner/repo/pulls/42 failed (exit 1).', error.message
  end

  # The header is copied into the message only when it reads as a permission list.
  def test_an_unexpected_header_value_is_not_repeated
    odd = REFUSED.sub('issues=write; pull_requests=write', '<script>')
    github = client([odd, 'gh: refused (HTTP 403)', STATUS.new(1)])

    error = assert_raises(Shaka::Error) { github.api('repos/owner/repo/issues/42/labels', method: 'POST') }
    refute_includes error.message, 'script'
  end
end
