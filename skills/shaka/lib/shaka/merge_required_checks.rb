# frozen_string_literal: true

require_relative 'error'
require_relative 'required_checks'

module Shaka
  # Refuses a merge unless every gating check, native or seam-declared, is passing.
  module MergeRequiredChecks
    EMPTY_REQUIRED_CHECKS = 'GitHub reported no required checks on this branch. Merge refuses that empty set. ' \
                            'If the branch is unprotected, enable branch protection or list merge.required_checks; ' \
                            'if required checks have not registered yet, wait and retry. ' \
                            'This is not unread evidence. In Ask mode, pass --empty-checks-confirmed-head for a head ' \
                            'the user told you to merge; Auto supplies no such approval.'

    private

    def verify_gate
      gate = RequiredChecks.new(@github, seam_names: @seam_required_checks).call
      verify_checks(gate.fetch('checks'), head: @head, confirmed_head: @empty_checks_confirmed_head)
      gate
    end

    # UNSTABLE can hide a new failure when Auto accepted a base failure. The consent check takes time.
    def recheck_auto_gates
      verify_gate if @auto && (@base_failures || @label_approval)
    end

    # confirmed_head names the head a user told the agent to merge knowing no check gates it.
    def verify_checks(checks, head: nil, confirmed_head: nil)
      verify_all_checks(@github.checks, checks) if @auto
      raise Error, 'No observable required checks; native readiness is unknown' unless checks.is_a?(Array)
      return verify_empty_confirmation(head, confirmed_head) if checks.empty?

      RequiredChecks.verify_passing!(checks)
    end

    # Under Auto, GitHub has to report CLEAN, as with ci_review_wait: all. Named base failures keep
    # GitHub at UNSTABLE, so they defer to the trusted wait: `none` and `one` accept UNSTABLE once
    # verify_all_checks has required every other check to pass, and `all` never accepts UNSTABLE.
    def merge_state_wait
      return @ci_review_wait unless @auto

      @base_failures&.any? ? @ci_review_wait : 'all'
    end

    # Auto merges also need every reported check on the head, required or not, to have passed,
    # except a non-required one that MergeBaseFailures finds failing on the base branch too.
    def verify_all_checks(checks, required)
      raise Error, 'Head checks are unknown; Auto cannot merge' unless checks.is_a?(Array)

      waiting = unexcused(checks, checks.reject { |check| passing_check?(check) }, required)
      return if waiting.empty?

      names = waiting.map { |check| check.is_a?(Hash) ? "#{check['name']} (#{check['state']})" : check.inspect }
      raise Error, "Auto merges only when every check on the head passed; not passing: #{names.join(', ')}. " \
                   'Wait with pr watch --auto, or hand the PR back under Ask'
    end

    # Drops the failures MergeBaseFailures finds on the base branch too. A check merge.required_checks
    # names counts as required.
    def unexcused(checks, waiting, required)
      return waiting unless @base_failures

      if required.is_a?(Array)
        names = required.filter_map { |check| check['name'] if check.is_a?(Hash) }.union(Array(@seam_required_checks))
      end
      waiting - @base_failures.excuse(checks.grep(Hash), names, @target.base)
    end

    def verify_empty_confirmation(head, confirmed_head)
      raise Error, EMPTY_REQUIRED_CHECKS unless confirmed_head
      return if confirmed_head == head

      raise Error, "Empty-checks confirmation names #{confirmed_head}, not the current head #{head}; " \
                   'ask the user to confirm this head'
    end

    # Reported only when the confirmation excused an empty set, so a merge result shows no check gated it.
    def excused_checks(gate, head)
      gate.fetch('checks').empty? ? { 'empty_required_checks_confirmed_head' => head } : {}
    end

    # What the last check read excused as base failures, so the result names the base commit it verified.
    def base_failure_evidence = @base_failures ? @base_failures.evidence : {}

    def verify_snapshot(pull, initial_target = nil, final: false)
      @target.verify_identity!(pull)
      initial_target&.validated!(pull, @github)
      verify_native_state(pull)
      @target.verify_hold_and_limits!(pull) if final
    end

    def verify_native_state(pull)
      verify_submission_mode(pull)
      unless pull['isInMergeQueue']
        verify_merge_state(pull, CiReviewWait.allowed_merge_states(merge_state_wait, pull['isMergeQueueEnabled']))
      end

      verify_review_state(pull)
    end

    def verify_submission_mode(pull)
      queue_enabled, in_queue = pull.values_at('isMergeQueueEnabled', 'isInMergeQueue')
      verify_queue_state(pull, queue_enabled, in_queue)
      return if in_queue || (pull.key?('autoMergeRequest') && pull['autoMergeRequest'].nil?)

      raise Error, 'Existing or unknown delayed auto-merge blocks immediate merge'
    end

    def verify_queue_state(pull, queue_enabled, in_queue)
      booleans = [true, false]
      raise Error, 'Merge queue state is unknown' unless booleans.include?(queue_enabled) && booleans.include?(in_queue)
      raise Error, 'Merge queue state is inconsistent' if in_queue && !queue_enabled
      raise Error, 'Merge queue state is inconsistent' unless in_queue || pull.fetch('mergeQueueEntry', false).nil?
    end

    def verify_merge_state(pull, allowed)
      return if allowed.include?(pull['mergeStateStatus'])

      raise Error, "GitHub merge state is not #{allowed.join(' or ')}: #{pull['mergeStateStatus'].inspect}"
    end

    def verify_review_state(pull)
      return if pull.key?('reviewDecision') && [nil, 'APPROVED'].include?(pull['reviewDecision'])

      raise Error, 'Required reviews are not satisfied or their state is unknown'
    end

    def passing_check?(check) = RequiredChecks.passing?(check)
  end
end
