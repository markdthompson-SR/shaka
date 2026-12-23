# frozen_string_literal: true

require_relative 'error'
require_relative 'merge_target'
require_relative 'merge_submission'
require_relative 'merge_queue_commit'
require_relative 'ci_review_wait'
require_relative 'required_checks'
require_relative 'merge_review_evidence'
require_relative 'merge_wait_review'
require_relative 'merge_required_checks'
require_relative 'merge_limits'
require_relative 'auto_merged_label'
require_relative 'attention_after_merge'
require_relative 'merge_walkthrough'
require_relative 'merge_approval_label'

module Shaka
  # Applies native GitHub gates; the calling skill must establish merge authority.
  class Merge
    include MergeRequiredChecks

    # The head a user told the agent to merge although no required check gates it, the
    # MergeRiskGate that sends PRs above merge.auto_merge_max_risk back to the user, the MergeHold
    # that stops a merge, whether the agent merges under Auto, where every head check must pass
    # and the merge is labeled, and the MergeBaseFailures Auto may merge past.
    attr_writer :empty_checks_confirmed_head, :risk_gate, :hold, :required_label_policy, :auto, :base_failures
    # The WalkthroughDue that says whether this PR owes a walkthrough when none is named.
    # The MergeApprovalLabel that stands for the Auto choice under Ask, or nil when the user chose.
    attr_writer :walkthrough_due, :label_approval
    # The Attention that clears the PR's wait labels once GitHub confirms the merge, or nil to leave them.
    attr_writer :attention

    # `review` takes MergeReviewEvidence's technical settings and final product checkpoint.
    def initialize(github, ci_review_wait: nil, seam_wait: nil, review: {}, seam_required_checks: nil)
      @github = github
      @seam_required_checks = seam_required_checks
      @ci_review_wait = CiReviewWait.effective(seam: seam_wait, override: ci_review_wait)
      @review_evidence = MergeReviewEvidence.new(github, **review)
    end

    # `squash_message` is a SquashMessage, or nil for the repository's squash default.
    def call(head:, base:, walkthrough: nil, limits: MergeLimits.new, squash_message: nil)
      @target = MergeTarget.required!(head, base, limits, @risk_gate, @hold)
      initial = approved_snapshot
      @submission = MergeSubmission.new(@github)
      @submission.message = squash_message
      @head = head
      verify_snapshot(initial, @target)
      gate = verify_gate
      evidence = verify_reviews(head, base, walkthrough, gate).merge(excused_checks(gate, head))
      labeled(submit(initial, head)).merge(evidence, base_failure_evidence)
    end

    private

    # A confirmed merge gains the Auto label and loses the wait labels; a queued PR keeps its labels until it merges.
    def labeled(result)
      AttentionAfterMerge.new(@attention).clear(AutoMergedLabel.new(@github, enabled: @auto).mark(result))
    end

    # The label chooses Auto and exempts nothing: the caller pairs it with --auto, whose gates all apply. It is
    # read before them and again for submission; the PR is then read afresh, so every later gate, the hold
    # included, sees what changed during those reads. GitHub cannot tie the merge to the label, so a change
    # after that read is not seen. A PR queued at the first read passed the label when it was enqueued.
    def approved_snapshot(initial = nil)
      pull = @github.snapshot
      return pull if @label_approval.nil? || (initial || pull)['isInMergeQueue']

      @approval = @label_approval.verify!(pull)
      @github.snapshot.tap { |fresh| @label_approval.present!(fresh) }
    end

    def submit(initial, head)
      return reconcile_queued_replay(initial, approved_snapshot(initial), head) if initial['isInMergeQueue']

      @submission.call(head, queue: initial.fetch('isMergeQueueEnabled')) { submission_snapshot(initial) }
                 .merge({ 'merge_approval' => @approval }.compact)
    end

    def submission_snapshot(initial)
      current = approved_snapshot(initial)
      verify_submission_target(initial, current)
      return current if current['isInMergeQueue']

      verify_final_review(@head)
      recheck_auto_gates
      current = prepare_queue(current)
      current['isInMergeQueue'] || !@required_label_policy ? current : verify_after_qa_lookup(current)
    end

    def verify_after_qa_lookup(current)
      # A QA decision recorded during the queue settings, review, or check reads also applies.
      labels = @required_label_policy.call
      return verify_qa_submission(labels, current) if labels

      # Keep consent and review before the last check pass, then observe any activation during those reads.
      current = approved_snapshot(current).tap { |fresh| verify_submission_target(current, fresh) }
      verify_final_review(@head) if @auto
      verify_gate if @auto || @seam_required_checks&.any?
      labels = @required_label_policy.call
      labels ? verify_qa_submission(labels, current) : final_unflagged_snapshot(current)
    end

    def final_unflagged_snapshot(current)
      @submission.unflagged_policy = @required_label_policy
      # The last QA lookup can outlast the review read before the required checks.
      MergeWaitReview.new(@github).refuse_open_findings! if @auto
      @github.snapshot.tap do |fresh|
        @label_approval&.present!(fresh) unless current['isInMergeQueue']
        verify_snapshot(fresh, final: true)
      end
    end

    def prepare_queue(current)
      prepared = MergeQueueCommit.prepare(@github, current)
      return current if prepared.equal?(current)

      @label_approval&.present!(prepared)
      verify_submission_target(current, prepared)
      prepared
    end

    def verify_submission_target(initial, current)
      verify_snapshot(current)
      @target.unchanged!(initial, current, @github)
    end

    def verify_final_review(head)
      @review_evidence.final_check(head)
      # A person has not seen the findings in Auto, so open findings stop submission.
      MergeWaitReview.new(@github).refuse_open_findings! if @auto
    end

    def verify_qa_submission(labels, current)
      prepared = current
      fresh = labels.verify_and_refresh!(current, consent: @label_approval) do
        verify_final_review(@head) if @auto
        verify_gate
        prepared = prepare_queue(current)
      end
      MergeWaitReview.new(@github).refuse_open_findings! if @auto
      verify_snapshot(fresh, final: true)
      return fresh if fresh['isInMergeQueue'] || !prepared['isInMergeQueue']

      raise Error, 'PR left the merge queue while verifying required labels; retry only after a meaningful change'
    end

    # The walkthrough explains the change; the attestation records that a separate review ran.
    # GitHub cannot catch a seam-declared check that fails while these are read, so they are read again.
    def verify_reviews(head, base, walkthrough, gate)
      MergeWalkthrough.new(@github, @walkthrough_due).verify!(walkthrough, head)
      evidence = { 'review_evidence' => @review_evidence.call(head, base:) }
      verify_gate unless gate['source'] == 'github'
      evidence
    end

    def reconcile_queued_replay(initial, current, head)
      verify_submission_target(initial, current) unless current['state'] == 'MERGED'
      @submission.reconcile_queued(initial, current, head)
    end
  end
end
