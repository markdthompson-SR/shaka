# frozen_string_literal: true

require_relative 'github_helper'
require 'shaka/publication/squash_message'

# A GitHub App installation token, such as a Cursor cloud agent's, gets 403 from GET /user. Every
# run of the app posts as one bot account, so Shaka cannot tell its own comments from another
# run's. It refuses to publish with that token, and says why, instead of failing with a bare 403.
class PublisherLoginTest < Minitest::Test
  include GitHubHelper

  INTEGRATION = 'gh: Resource not accessible by integration (HTTP 403)'

  def test_a_personal_token_publishes_as_its_user
    github = client(response({ 'login' => 'justin808' }))

    assert_equal 'justin808', github.viewer_login
    assert_equal 1, @calls.size
  end

  # GITHUB_TOKEN answered GraphQL viewer with github-actions[bot] in a probe run on 2026-12-03.
  def test_an_installation_token_is_refused_with_its_bot_account_named
    github = client(refused_user, installation, viewer('cursor[bot]'))

    error = assert_raises(Shaka::Error) { github.viewer_login }
    assert_includes error.message, 'publishes as cursor[bot], which every run of the app shares'
    assert_includes error.message, 'gh auth login'
    assert_equal(%w[user installation/repositories?per_page=1 graphql], @calls.map { |argv, _| argv[2] })
  end

  # The refusal still explains itself when GitHub will not name the account.
  def test_an_installation_token_without_a_named_bot_is_still_explained
    [failed(INTEGRATION), viewer('justin808'), response({ 'data' => { 'viewer' => {} } })].each do |answer|
      github = client(refused_user, installation, answer)

      error = assert_raises(Shaka::Error) { github.viewer_login }
      assert_includes error.message, "publishes as the app's bot account"
    end
  end

  # A 403 from a token that is not an installation token keeps its own failure.
  def test_a_refused_user_read_without_an_installation_keeps_the_refusal
    github = client(refused_user, failed('gh: You must authenticate with an installation access token (HTTP 403)'))

    error = assert_raises(Shaka::Error) { github.viewer_login }
    assert_equal 403, error.http_status
    assert_includes error.message, 'gh api user failed'
  end

  # Only a refusal can mean an installation token; a bad credential or an outage keeps its own error.
  def test_other_user_read_failures_do_not_look_for_an_installation
    [401, 500].each do |status|
      github = client(failed("gh: failure (HTTP #{status})"))

      error = assert_raises(Shaka::Error) { github.viewer_login }
      assert_equal status, error.http_status
      assert_equal 1, @calls.size
    end
  end

  # Every command that needs the publishing account goes through the same lookup.
  def test_resolving_a_thread_with_an_installation_token_is_refused_before_any_thread_read
    github = client(refused_user, installation, viewer('cursor[bot]'))

    error = assert_raises(Shaka::Error) { github.resolve_thread('PRRT_kwDOExample') }
    assert_includes error.message, 'cursor[bot]'
    assert_equal 3, @calls.size
  end

  # The squash message is a new comment, so an app token stops before posting it.
  def test_a_squash_message_from_an_installation_token_is_refused_before_posting
    message = Shaka::SquashMessage.new({ 'title' => 'T', 'body' => 'B' }, number: 42)
    github = client(snapshot_response, refused_user, installation, viewer('cursor[bot]'))

    error = assert_raises(Shaka::Error) { github.squash_comment(head: HEAD, message:) }
    assert_includes error.message, 'cursor[bot]'
    refute(@calls.any? { |argv, _| argv.include?('POST') && argv[2].end_with?('/comments') })
  end

  private

  def refused_user = failed(INTEGRATION)
  def installation = response({ 'total_count' => 1, 'repositories' => [{ 'full_name' => 'owner/repo' }] })
  def viewer(login) = response({ 'data' => { 'viewer' => { 'login' => login } } })
  def failed(stderr) = ['{"message":"refused"}', stderr, STATUS.new(1)]
end
