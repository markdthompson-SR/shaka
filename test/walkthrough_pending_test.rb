# frozen_string_literal: true

require_relative 'test_helper'
require 'shaka/github'

# Interrupts while a cloud walkthrough is pending: before submission starts it is deleted; after, it is left alone.
class WalkthroughPendingTest < Minitest::Test
  HEAD = 'a' * 40

  # Creates review 7 pending and records every other request; `interrupt` names the step that is interrupted.
  class PendingGitHub < Shaka::GitHub
    attr_reader :requests

    def initialize(interrupt)
      super('owner/repo', 42)
      @interrupt = interrupt
      @requests = []
    end

    def api(path, method: 'GET', **)
      @requests << [method, path]
      raise Interrupt if @interrupt == :submit && path.end_with?('/events')

      method == 'DELETE' ? {} : { 'id' => 7, 'state' => 'PENDING', 'commit_id' => HEAD, 'body' => 'Body.' }
    end

    def create_walkthrough(*, **) = { 'id' => 7 }

    def verify_head(_head, **) = @interrupt == :head_check ? raise(Interrupt) : {}

    def stored_body(*) = '<p>Body.</p>'
  end

  def test_an_interrupt_before_submission_deletes_the_review_and_says_nothing_was_published
    github = PendingGitHub.new(:head_check)

    error = assert_raises(Shaka::Error) { github.send(:pending_walkthrough, HEAD, 'Body.') { nil } }
    assert_equal 'Interrupted. The pending review was deleted; nothing was published.', error.message
    assert_includes github.requests, ['DELETE', 'repos/owner/repo/pulls/42/reviews/7']
  end

  def test_an_interrupt_once_submission_has_started_leaves_the_review_alone
    github = PendingGitHub.new(:submit)

    assert_raises(Interrupt) { github.send(:pending_walkthrough, HEAD, 'Body.') { nil } }
    refute(github.requests.any? { |method, _| method == 'DELETE' })
  end
end
