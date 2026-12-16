# frozen_string_literal: true

require_relative 'attention'
require_relative 'merge_approval_label'
require_relative 'merge_description_gate'
require_relative 'merge_wait_review'
require_relative 'status'

module Shaka
  # Checks what the maintainer would see before applying the merge approval label.
  # Where GitHub refuses GraphQL, it reads over REST and names the fields REST cannot read; GitHub still
  # enforces review approval and the merge queue when the maintainer clicks merge.
  class MergeHandoff
    def initialize(github, seam_required_checks:, review:, required_label_policy:, hold: nil)
      @github = github
      @status = Status.new(github, seam_required_checks:, rest_fallback: true, include_body: true)
      @review = MergeWaitReview.new(github, **review)
      @required_label_policy = required_label_policy
      @selected_hold = hold || MergeHold.new
    end

    def call(qa_only: false, head: nil)
      snapshot, result = review_snapshot(head)
      proof = nil
      qa = @required_labels&.handoff(snapshot) { |verified| proof = verified } || {}
      if qa_only && qa.empty?
        raise Error, 'No required approval labels are pending. Continue the normal Ask or Auto handoff.'
      end

      snapshot = passing_snapshot(snapshot) if @required_labels
      attention = Attention.new(@github, manage_qa: !@required_labels.nil?, hold: @hold)
      return waiting_for_qa(attention, snapshot, result, qa) unless qa.empty?

      label_merge_wait(attention, snapshot, result, proof)
    end

    private

    def label_merge_wait(attention, snapshot, result, proof)
      if @required_labels
        missing = @required_labels.unapplied_labels(snapshot)
        return waiting_for_qa(attention, snapshot, result, 'requiredLabelsPending' => missing) unless missing.empty?
      end

      ready = attention.call(state: 'merge', expected: snapshot) do |fresh|
        verify_approval_before_attention!(fresh, proof)
      end
      ready.merge(result, snapshot.slice('readOver', 'unknownFields'),
                  'merge_approval_label' => MergeApprovalLabel.new(@github).ensure_repository_label)
    end

    def verify_approval_before_attention!(snapshot, proof)
      return @required_labels.verify_current!(snapshot, proof) if @required_labels
      return unless @required_label_policy.call

      raise Error, 'QA became required during the handoff. Recheck approvals before marking the PR ready.'
    end

    def waiting_for_qa(attention, snapshot, result, details)
      attention.call(state: 'qa', expected: snapshot).merge(result, snapshot.slice('readOver', 'unknownFields'),
                                                            details)
    end

    def review_snapshot(head)
      reviewed = @github.state_snapshot
      open!(reviewed)
      raise Error, 'PR head changed while preparing the handoff; retry.' if head && head != reviewed['headRefOid']

      review = @review.check!(reviewed)
      @required_labels = @required_label_policy.call
      @hold = @required_labels && @selected_hold
      snapshot = passing_snapshot(reviewed)
      [snapshot, { 'review' => review }.merge(snapshot.slice('readOver', 'unknownFields'))]
    end

    def passing_snapshot(reviewed)
      snapshot = @status.call
      verify_same_target!(reviewed, snapshot)
      @hold&.verify!(snapshot)
      RequiredChecks.verify_passing!(snapshot['requiredChecks'])
      snapshot
    end

    def verify_same_target!(reviewed, snapshot)
      open!(snapshot)
      head, base = reviewed.values_at('headRefOid', 'baseRefName')
      raise Error, 'PR head changed while preparing the merge wait; retry.' if head != snapshot['headRefOid']
      raise Error, 'PR base changed while preparing the merge wait; retry.' if base != snapshot['baseRefName']
    end

    # A draft or a description with a warning banner or open decisions contradicts asking a person to merge.
    def open!(snapshot)
      raise Error, 'Pull request is not open.' unless snapshot['state'] == 'OPEN'
      if snapshot['isDraft'] != false
        raise Error, "PR ##{@github.number} is a draft, which GitHub cannot merge. Mark it ready for review " \
                     "(`gh pr ready #{@github.number} --repo #{@github.repository}`), wait for the checks and " \
                     'reviews that starts, then retry.'
      end

      MergeDescriptionGate.verify!(snapshot['body'])
    end
  end
end
