# frozen_string_literal: true

module Shaka
  class Finish
    # Compares a reread plan with the plan the finish's evidence came from and names what to do before the next
    # publication. Any new head, the finish's own fix included, starts the finish again.
    module Reread
      module_function

      # `drafted` is true when this finish published a blocked checkpoint, which makes the PR a draft, since
      # `before` was read.
      def decide(before, now, drafted: false)
        draft_reason(before, now, drafted) || moved_reason(before, now) || base_reason(before, now) ||
          checks_reason(before, now)
      end

      # A draft the author made stops before anything else, so no refresh can save it into a later baseline.
      def draft_reason(before, now, drafted)
        return unless now['draft'] && !before['draft'] && !drafted

        action('stop', 'The PR became a draft, and no checkpoint of this finish made it one.')
      end

      def moved_reason(before, now)
        return action('restart', 'The PR was retargeted to another base.') if now['base'] != before['base']

        action('restart', 'The PR has a new head.') if now['head'] != before['head']
      end

      # The checkpoint diffs against the merge base, so a reread must know it, and a base that moved matters only
      # when it moved the merge base. A saved plan without one is replaced once the merge base is known.
      def base_reason(before, now)
        return action('fetch_base', 'Fetch the head and base_head, then reread.') if now['merge_base'].nil?
        return if now['merge_base'] == before['merge_base']
        if before['merge_base'].nil? && now['base_head'] == before['base_head']
          return action('refresh', 'The merge base is now known; save this plan.')
        end

        action('restart', 'The base moved under the PR.')
      end

      def checks_reason(before, now)
        qa = %w[qaRequired requiredLabelsPending requiredLabelsUnavailable]
        return action('refresh', 'QA approval state changed; save this plan.') if now.slice(*qa) != before.slice(*qa)

        if now.dig('hosted_checks', 'states') != before.dig('hosted_checks', 'states')
          return action('refresh', 'Only hosted check results changed.')
        end

        action('continue', 'Nothing that the evidence depends on changed.')
      end

      def action(name, reason) = { 'action' => name, 'reason' => reason }

      private_class_method :draft_reason, :moved_reason, :base_reason, :checks_reason, :action
    end
  end
end
