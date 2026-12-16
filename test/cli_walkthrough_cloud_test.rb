# frozen_string_literal: true

require_relative 'private_delivery_helper'

# A fake GitHub that answers as Claude Code cloud sessions do: GraphQL and the Markdown renderer
# are refused, and REST works.
module CloudWalkthroughFixture
  include PrivateDeliveryFixture

  NOTE = { 'path' => 'feature', 'from' => 'feature', 'body' => 'Start here.' }.freeze

  private

  def with_cloud
    with_trial do
      write_executable(@state, 'gh', File.read(File.join(__dir__, 'support/cloud_walkthrough_gh.rb')))
      File.write(File.join(@state, 'pull.json'), JSON.generate('head' => @ref, 'html' => '<p>Fine.</p>'))
      yield
    end
  end

  def walkthrough_file(notes: nil)
    path = super()
    data = JSON.parse(File.read(path))
    File.write(path, JSON.generate(notes ? data.merge('notes' => notes) : data))
    path
  end

  # The body of the last POST to `endpoint`, or nil when none was sent.
  def posted(endpoint)
    calls = File.readlines(File.join(@state, 'calls.jsonl')).map { |line| JSON.parse(line) }
    calls.reverse.find { |call| call[1] == endpoint && call.include?('POST') }&.last
  end
end

# Publishes a walkthrough where GitHub refuses GraphQL and its Markdown renderer: the review is
# checked while pending and submitted only once its stored rendering passes.
class CliWalkthroughCloudTest < Minitest::Test
  include CloudWalkthroughFixture

  def test_a_walkthrough_is_checked_while_pending_then_submitted
    with_cloud do
      published = invoke('walkthrough', '--head', @ref, '--content-file', walkthrough_file)

      assert_equal 'COMMENTED', published['state']
      assert_equal Shaka::WalkthroughPending::CHECKED_PENDING, published['rendering']
      created = posted('repos/owner/repo/pulls/1/reviews')
      refute created.key?('event'), 'the review must be created pending'
      assert_equal({ 'event' => 'COMMENT' }, posted('repos/owner/repo/pulls/1/reviews/7/events'))
    end
  end

  # Earlier walkthroughs cannot be collapsed there, so new notes would stand beside the old ones.
  def test_notes_are_refused_before_anything_is_created
    with_cloud do
      invoke('walkthrough', '--head', @ref, '--content-file', walkthrough_file(notes: [NOTE]),
             exit_code: 1, error: 'publish the walkthrough without notes')
      assert_nil posted('repos/owner/repo/pulls/1/reviews')
    end
  end

  def test_a_stored_rendering_that_fails_a_check_deletes_the_pending_review
    with_cloud do
      alter_pull { |pull| pull['html'] = '<p>Line one\nline two.</p>' }
      invoke('walkthrough', '--head', @ref, '--content-file', walkthrough_file,
             exit_code: 1, error: 'The pending review was deleted; nothing was published.')

      pull = JSON.parse(File.read(File.join(@state, 'pull.json')))
      assert pull['deleted']
      assert_nil posted('repos/owner/repo/pulls/1/reviews/7/events')
    end
  end

  def test_a_blank_stored_rendering_deletes_the_pending_review
    with_cloud do
      alter_pull { |pull| pull['html'] = ' ' }
      invoke('walkthrough', '--head', @ref, '--content-file', walkthrough_file,
             exit_code: 1, error: 'GitHub returned no stored rendering to check.')
      assert_nil posted('repos/owner/repo/pulls/1/reviews/7/events')
    end
  end

  def test_a_failed_delete_names_the_pending_review
    with_cloud do
      alter_pull { |pull| pull.merge!('html' => '<p>Line one\nline two.</p>', 'delete_fails' => true) }
      invoke('walkthrough', '--head', @ref, '--content-file', walkthrough_file,
             exit_code: 1, error: 'Deleting pending review 7 failed')
    end
  end

  def test_a_head_that_moves_while_the_review_is_pending_deletes_it
    with_cloud do
      alter_pull { |pull| pull['moved_head'] = 'b' * 40 }
      invoke('walkthrough', '--head', @ref, '--content-file', walkthrough_file,
             exit_code: 1, error: 'The pending review was deleted; nothing was published.')
      assert_nil posted('repos/owner/repo/pulls/1/reviews/7/events')
    end
  end

  def test_a_retarget_while_the_review_is_pending_deletes_it
    with_cloud do
      alter_pull { |pull| pull['moved_base'] = 'release' }
      invoke('walkthrough', '--head', @ref, '--content-file', walkthrough_file,
             exit_code: 1, error: 'base changed to release while the walkthrough was pending.')
      assert_nil posted('repos/owner/repo/pulls/1/reviews/7/events')
    end
  end

  def test_a_failed_submission_leaves_the_review_for_the_person_to_inspect
    with_cloud do
      alter_pull { |pull| pull['submit_fails'] = true }
      invoke('walkthrough', '--head', @ref, '--content-file', walkthrough_file,
             exit_code: 1, error: 'may still be pending; if it is, delete it on the pull request')
      invoke('walkthrough', '--head', @ref, '--content-file', walkthrough_file,
             exit_code: 1, error: 'If an earlier run left it, delete it on the pull request')
    end
  end
end
