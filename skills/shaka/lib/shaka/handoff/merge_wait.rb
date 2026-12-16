# frozen_string_literal: true

require_relative '../merge_description_gate'
require_relative '../merge_wait_review'

module Shaka
  # Reports what a PR labeled as waiting for QA or merge approval still lacks.
  module HandoffMergeWait
    MERGE_METHODS = %w[queue squash].freeze

    private

    def readiness_wait? = merge_requested? || qa_requested?

    def confirmed_merge_method_for(snapshot)
      return unless @merge_method_confirmation

      head, base, method = @merge_method_confirmation.values_at(:head, :base, :confirmed_merge_method)
      return method if MERGE_METHODS.include?(method) && head == snapshot['headRefOid'] &&
                       base && base == snapshot['baseRefName']

      raise Error, 'Merge method confirmation must match the live head and base.'
    end

    def unread_method_fact(snapshot, live)
      method = confirmed_merge_method_for(snapshot)
      return confirmed_queue_fact if method == 'queue'
      return squash_message_fact(live) if method == 'squash'

      if Handoff::SquashNote.new(@github).head == live
        return note('merge method unread', 'Confirm the merge method in GitHub. The current squash message ' \
                                           'is available if the base uses direct squash merging.')
      end

      owe('merge method unread', 'Confirm the merge method and commit message in GitHub. Rerun handoff with ' \
                                 '--head SHA --base BRANCH --confirmed-merge-method queue or squash.')
    end

    def confirmed_queue_fact
      note('merge queue confirmed', 'Only enqueue after verifying in GitHub that the queue does not copy the PR ' \
                                    'description into the merge commit. ' \
                                    'Leave the PR open if the defaults are unreadable.')
    end

    # GitHub cannot merge a draft, so a person sent to merge one finds no button.
    def draft_fact(snapshot)
      return if snapshot['isDraft'] == false || !readiness_wait?

      label = merge_requested? ? Attention::LABELS.fetch('merge') : Attention::QA_LABEL
      owe('draft', "#{label} is set on a draft; mark the PR ready for review, or remove the label.")
    end

    def description_blockers_fact
      return unless readiness_wait?

      body = pull['body']
      warning = MergeDescriptionGate.warning_blocker(body)
      decisions = MergeDescriptionGate.decisions_blocker(body)
      label = decisions == MergeDescriptionGate::MALFORMED_REGION ? 'malformed description' : 'open decisions'
      facts = [warning && owe('merge warning', warning), decisions && owe(label, decisions)].compact
      facts.join(' · ') unless facts.empty?
    end

    # A missing review can be an authorized waiver, which GitHub does not record.
    # The attention and merge commands check review or require the waiver when acting.
    def review_fact(snapshot)
      return unless @review && readiness_wait?

      @review.check!(snapshot)
      nil
    rescue MergeReviewEvidence::Missing
      note('no local review', "No published local review covers #{snapshot['headRefOid']}; unless review was " \
                              'skipped on purpose, remove the label and publish it.')
    rescue Error => e
      owe('local review owed', e.message)
    end

    def checkpoint_fact(live)
      return unless @checkpoint && readiness_wait?

      @checkpoint.call(live)
      "checkpoint #{live[0, Handoff::SHORT]}"
    rescue Error => e
      owe('checkpoint owed', e.message)
    end
  end
end
