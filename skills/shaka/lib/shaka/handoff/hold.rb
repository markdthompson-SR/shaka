# frozen_string_literal: true

require_relative '../attention'
require_relative '../merge_hold'

module Shaka
  # Reports the pull request's attention label alongside any label-based merge gates.
  module HandoffHold
    # The trusted MergeHold; unset applies the shipped hold labels.
    attr_writer :hold

    private

    def read_qa_policy
      @qa_policy_error = nil
      @required_labels = @required_label_policy.call if @required_label_policy
    rescue Error => e
      @required_labels = nil
      @qa_policy_error = e.message
    end

    # Reads the PR's labels once for both the attention label and the hold.
    def read_labels(snapshot)
      attention = Attention.new(@github, manage_qa: !@required_labels.nil?)
      @names = attention.all
      @labels = attention.current(@names)
      @qa = qa_evidence(snapshot)
      @qa_pending = @qa.fetch('requiredLabelsPending', [])
      @notes << @qa['requiredLabelsUnavailable'] if @qa.key?('requiredLabelsUnavailable')
    end

    def qa_evidence(snapshot)
      return {} if held_label || @labels.any? { |label| label.casecmp?(Attention::LABELS['answer']) }

      @required_labels&.handoff(snapshot) || {}
    end

    def qa_record_fact
      return owe('QA record unavailable', @qa_policy_error) if @qa_policy_error
      return unless @qa_expected && !@required_labels

      owe('QA record pending', 'GitHub has no QA decision record for this PR. Run record-qa before stopping.')
    end

    def qa_details(snapshot)
      return {} unless snapshot['state'] == 'OPEN'
      return { 'requiredLabelsUnavailable' => @qa_policy_error } if @qa_policy_error
      return {} unless @required_labels

      @qa.merge('qaRequired' => true)
    end

    def ready_attention_fact(snapshot)
      checks = snapshot['requiredChecks']
      if @labels.one? && qa_requested? && !passing?(checks)
        return owe(Attention::QA_LABEL, 'awaiting-qa is set while required checks are not all passing.')
      end
      return qa_wait_fact if @qa_pending.any? && (merge_requested? || qa_requested?)

      label_fact(checks)
    end

    def qa_wait_fact
      waiting = "waiting for required labels: #{@qa_pending.join(', ')}"
      return waiting if @labels.one? && qa_requested?

      owe(waiting, 'Use `attention --state qa` once other gates pass to mark the required approvals pending.')
    end

    def qa_requested? = @labels.any? { |label| label.casecmp?(Attention::QA_LABEL) }

    # One label names the decision the PR waits on.
    def label_fact(checks)
      return woken_fact if @woken_by && !held?(checks)
      return empty_attention_fact if @labels.empty?
      return owe(@labels.join('+'), "Keep exactly one attention label; found #{list}.") if @labels.length > 1

      if merge_requested? && !passing?(checks)
        @owed << 'awaiting-merge-approval is set while required checks are not all passing.'
      end
      report_stale_qa_wait
      @labels.first
    end

    def empty_attention_fact
      if @qa_policy_error && @names.any? { |label| label.casecmp?(Attention::QA_LABEL) }
        return 'QA attention unverified'
      end

      owe('no awaiting label', 'Set the attention label for what the PR waits on.')
    end

    def report_stale_qa_wait
      return unless qa_requested? && @qa_pending.empty? && !held_label

      @owed << 'Required approvals are satisfied. Clear awaiting-qa and continue the normal Ask or Auto handoff.'
    end

    # A wake source replaces the label because the agent acts next.
    def woken_fact
      return "woken by #{@woken_by}" if @labels.empty?

      owe(@labels.join('+'), "Remove #{list}; #{@woken_by} wakes the agent, not a person.")
    end

    def held_label = (@hold || MergeHold.new).label(@names)

    def hold_fact
      label = held_label
      note("held by #{label}", "#{label} holds this PR; `merge` refuses it until a person removes the label.") if label
    end
  end
end
