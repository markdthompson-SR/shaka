# frozen_string_literal: true

require_relative 'merge_test'
require 'shaka/post_implementation/evidence'
require 'shaka/publication/squash_message'

class MergeFinalCheckpointTest < Minitest::Test
  include MergeFixtures

  def product_comment(state, id: 1, adequacy: nil)
    marker = "#{Shaka::PostImplementationEvidence.adequacy(adequacy)}\n" if adequacy
    { 'id' => id, 'created_at' => '2026-10-01T00:00:00Z', 'user' => { 'login' => 'shaka-agent' },
      'body' => "<!-- shaka:reply:post-implementation-aaaaaaa-abc12345 -->\nReport\n\n" \
                "#{marker}#{Shaka::PostImplementationEvidence.attestation(HEAD, state)}" }
  end

  def merge_with_adequacy(adequacy, confirmed: nil)
    @client.comments << product_comment('ready', adequacy:)
    checkpoint = Shaka::PostImplementationEvidence.new(@client)
    message = Shaka::SquashMessage.new({ 'title' => 'Fix', 'body' => 'Reason.' }, number: 42)
    Shaka::Merge.new(@client, review: { checkpoint:, adequacy_confirmed_head: confirmed })
                .call(head: HEAD, base: BASE, walkthrough: 17, squash_message: message)
  end

  def test_inadequate_verification_stops_an_unconfirmed_agent_merge
    error = assert_raises(Shaka::Error) { merge_with_adequacy('inadequate') }
    assert_includes error.message, 'verification for this head is inadequate'
    assert_empty @client.mutations
  end

  def test_a_confirmation_for_another_head_does_not_excuse_inadequate_verification
    assert_raises(Shaka::Error) { merge_with_adequacy('inadequate', confirmed: 'c' * 40) }
    assert_empty @client.mutations
  end

  def test_the_user_approving_this_head_lets_inadequate_verification_merge
    assert_equal 'MERGED', merge_with_adequacy('inadequate', confirmed: HEAD)['state']
  end

  def test_a_verdict_that_cannot_judge_the_verification_also_stops_the_merge
    error = assert_raises(Shaka::Error) { merge_with_adequacy('cannot judge') }
    assert_includes error.message, 'is cannot judge'
    assert_empty @client.mutations
  end

  def test_verification_judged_adequate_merges
    ['adequate', 'adequate with named gaps'].each do |verdict|
      setup
      assert_equal 'MERGED', merge_with_adequacy(verdict)['state']
    end
  end

  def publish_during_last_snapshot(comment)
    snapshot = @client.method(:snapshot)
    reads = 0
    @client.define_singleton_method(:snapshot) do
      result = snapshot.call
      comments << comment if (reads += 1) == 2
      result
    end
  end

  def test_a_blocking_checkpoint_arriving_during_the_last_native_read_prevents_submission
    @client.comments << product_comment('ready')
    checkpoint = Shaka::PostImplementationEvidence.new(@client)
    assert_equal 'ready', checkpoint.call(HEAD)['basis']
    publish_during_last_snapshot(product_comment('blocked', id: 2))
    @merge = Shaka::Merge.new(@client, review: { checkpoint: })

    assert_blocked(/Checkpoint is missing, stale, or blocked/)
  end

  def test_ready_checkpoint_and_supplied_message_allow_normal_merge
    @client.comments << product_comment('ready')
    checkpoint = Shaka::PostImplementationEvidence.new(@client)
    message = Shaka::SquashMessage.new({ 'title' => 'Fix', 'body' => 'Reason.' }, number: 42)
    merge = Shaka::Merge.new(@client, review: { checkpoint: })

    result = merge.call(head: HEAD, base: BASE, walkthrough: 17, squash_message: message)
    assert_equal 'MERGED', result['state']
    assert_equal 'Reason.', @client.mutations.first.last['body']
  end
end

class MergeDescriptionGateTest < Minitest::Test
  include MergeFixtures

  WARNING = "#{Shaka::MergeWarningRegion::OPEN}\n> **Not ready to merge**\n" \
            "#{Shaka::MergeWarningRegion::CLOSE}\n\nSummary".freeze
  DECISIONS = "#{Shaka::Publishing::OPEN_MARK}\n#{Shaka::PublicationSections::MARKER}\n" \
              "## Decisions to make\n- Ship?\n#{Shaka::Publishing::CLOSE_MARK}".freeze
  UNWRAPPED_DECISIONS = "#{Shaka::PublicationSections::MARKER}\n## Decisions to make\n- Ship?".freeze
  OUTSIDE_DECISIONS = "#{Shaka::Publishing::OPEN_MARK}\nClean.\n#{Shaka::Publishing::CLOSE_MARK}\n\n" \
                      "#{UNWRAPPED_DECISIONS}".freeze
  MALFORMED_REGION = "#{Shaka::Publishing::OPEN_MARK}\nSummary\n#{Shaka::Publishing::OPEN_MARK}".freeze

  def test_merge_refuses_a_pr_with_a_merge_warning_banner_or_open_decisions
    [[WARNING, /merge warning banner/], [Shaka::MergeWarningRegion::OPEN, /malformed merge warning/],
     [DECISIONS, /Decisions to make/], [UNWRAPPED_DECISIONS, /Decisions to make/],
     [OUTSIDE_DECISIONS, /Decisions to make/], [MALFORMED_REGION, /malformed Shaka managed-region/]]
      .each do |body, pattern|
      @client.snapshots = [snapshot.merge('body' => body)]
      assert_blocked(pattern)
    end
  end

  def test_a_warning_banner_arriving_before_submission_blocks_merge
    @client.snapshots = [snapshot.merge('body' => 'Clean'), snapshot.merge('body' => WARNING)]
    assert_blocked(/merge warning banner/)
  end
end
