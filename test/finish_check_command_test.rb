# frozen_string_literal: true

require_relative 'finish_check_fixture'
require 'shaka/finish_check/command'

# The command the workflow runs: its options must reach the check and the status write.
class FinishCheckCommandTest < Minitest::Test
  include FinishCheckFixture

  def run_command(github, *arguments)
    out, = capture_io do
      @status = Shaka::FinishCheck::Command.run(['owner/repo', '7', *arguments], client: ->(*) { github })
    end
    [@status, JSON.parse(out)]
  end

  def test_publish_writes_the_status_and_only_named_authors_are_exempt
    github = FakeGitHub.new(pull: pull_data(author: 'dependabot[bot]', body: ''), comments: [])
    status, result = run_command(github, '--publish', '--exempt', 'release-bot', '--target-url', 'https://run')

    assert_equal [0, 'failure'], [status, result['state']]
    path, fields = github.statuses.fetch(0)
    assert_equal ["repos/owner/repo/statuses/#{HEAD}", 'failure', 'https://run'],
                 [path, fields[:state], fields[:target_url]]
  end

  def test_without_publish_nothing_is_written
    github = FakeGitHub.new(pull: pull_data, comments: [checkpoint])
    status, result = run_command(github)

    assert_equal [0, 'success', false], [status, result['state'], result['published']]
    assert_empty github.statuses
  end

  def test_an_invalid_head_is_refused
    _, err = capture_io { assert_equal 1, Shaka::FinishCheck::Command.run(['owner/repo', '7', '--head', 'nothex']) }

    assert_match(/invalid argument/, err)
  end
end
