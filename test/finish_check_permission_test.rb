# frozen_string_literal: true

require_relative 'finish_check_fixture'

# Whose checkpoint counts, and when the author's current permission is read.
class FinishCheckPermissionTest < Minitest::Test
  include FinishCheckFixture

  def test_a_failed_permission_lookup_is_an_error_not_a_guess
    github = FakeGitHub.new(pull: pull_data, comments: [checkpoint])
    github.fail_permission = true

    assert_equal 'error', Shaka::FinishCheck.new(github).call['state']
  end

  def test_exemptions_and_listed_users_never_wait_on_the_permission_lookup
    exempt = FakeGitHub.new(pull: pull_data(author: 'dependabot[bot]', body: ''), comments: [])
    listed = FakeGitHub.new(pull: pull_data, comments: [checkpoint(author: 'maintainer')])
    [exempt, listed].each { it.fail_permission = true }

    assert_equal(%w[success success], [exempt, listed].map { Shaka::FinishCheck.new(it, exempt: EXEMPT).call['state'] })
  end

  def test_a_listed_finish_with_a_skip_line_never_waits_on_the_permission_lookup
    github = FakeGitHub.new(pull: pull_data(body: "#{REGION}Shaka: skip — later"),
                            comments: [checkpoint(author: 'maintainer')])
    github.fail_permission = true

    assert_equal 'success', Shaka::FinishCheck.new(github).call['state']
  end

  def test_the_authors_newer_blocked_checkpoint_overrides_a_listed_users_older_ready_one
    comments = [checkpoint(author: 'maintainer', id: 1), checkpoint('blocked', author: 'dev', id: 2)]
    newer_blocked, = check(comments:)
    newer_ready, = check(comments: [checkpoint('blocked', author: 'dev', id: 1),
                                    checkpoint(author: 'maintainer', id: 2)])

    assert_equal %w[failure success], [newer_blocked['state'], newer_ready['state']]
  end

  def test_two_passing_checkpoints_need_no_permission_lookup
    github = FakeGitHub.new(pull: pull_data, comments: [checkpoint(author: 'maintainer', id: 1), checkpoint(id: 2)])
    github.fail_permission = true

    assert_equal 'success', Shaka::FinishCheck.new(github).call['state']
  end

  def test_a_writers_skip_line_reports_its_reason_even_when_a_checkpoint_passes
    result, = check(comments: [checkpoint], body: "#{REGION}Shaka: skip — outage")

    assert_equal 'Skipped: outage', result['description']
  end

  def test_an_app_bot_author_needs_a_listed_users_checkpoint
    own, = check(comments: [checkpoint(author: 'cursor[bot]')], author: 'cursor[bot]')
    listed, = check(comments: [checkpoint(author: 'maintainer')], author: 'cursor[bot]')

    assert_equal %w[failure success], [own['state'], listed['state']]
  end
end
