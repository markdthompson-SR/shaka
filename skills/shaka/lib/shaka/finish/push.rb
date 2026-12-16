# frozen_string_literal: true

require_relative '../branch_head'
require_relative '../configuration/feature_guard'
require_relative '../error'

module Shaka
  class Finish
    # Pushes a finish's fix commits onto the PR's own branch: ordinary descendants of the head the finish read,
    # sent only when origin's push URL names the PR's head repository, leased on that head, and never rewriting.
    # The destination check and the push share one BranchHead, whose push checks the URL again.
    class Push
      UNKNOWN = 'The push may have landed. Pause, run `branch check` to see where origin is, and report the ' \
                'attempted head; never describe the fix as unapplied until origin shows it is absent.'

      # `plan` is a fresh plan of the live PR, read without accepting a draft; `head` is the saved plan's head, which
      # the fix commits build on; `tip` is the last fix commit the agent inspected.
      def initialize(plan, head:, tip:, root:, names: Finish.method(:names_repository?))
        @plan = plan
        @head = head
        @tip = tip
        @root = root
        @names = names
      end

      def run
        fixes = destination!
        branch = BranchHead.new(root: @root)
        on_branch!(branch, fixes)
        local = accepted!(branch)
        raise Error, "#{fixes['branch']} has no commit after #{@head}; commit the fix first." if local == @head
        raise Error, "#{fixes['branch']} is at #{local}, not the inspected #{@tip}; nothing pushed." if local != @tip

        # A fix that adds Shaka settings needs the setup or migration flow, which a finish does not run.
        Configuration::FeatureGuard.check(root: @root, base: @head, head: local)
        pushed!(branch, local, fixes).merge('fixes' => fixes)
      end

      private

      # The push leases on the plan head and sends the tip the settings guard inspected; a branch whose check moved
      # off either since stays unpushed. A push that landed, or may have, comes back as a pause instead.
      def pushed!(branch, local, fixes)
        result = landed(branch, local)
        return result unless result['pushed'] == false

        raise Error, "#{fixes['branch']} or its accepted head moved after the finish checked them; nothing pushed."
      end

      # A push that fails or times out may still have landed, even when origin still shows the plan head, so an
      # error pauses: with the pushed head when origin holds the fix, otherwise with the attempted one. Only
      # origin's own rejection of the update proves nothing landed.
      def landed(branch, local)
        branch.push(expect: { 'local' => local, 'accepted' => @head })
      rescue Error, SystemCallError => e
        raise if e.is_a?(BranchHead::Rejected)

        live = remote_tip(branch)
        if live == local
          return { 'state' => 'unconfirmed', 'branch' => branch.branch, 'pushed' => true, 'pushed_head' => local,
                   'guidance' => BranchHead::GUIDANCE.fetch('unconfirmed') }
        end

        { 'state' => 'unknown', 'branch' => branch.branch, 'pushed' => nil, 'attempted' => local, 'live' => live,
          'guidance' => UNKNOWN }
      end

      # Nil when the branch cannot be read again, which leaves the push's outcome unknown.
      def remote_tip(branch)
        branch.check['live']
      rescue Error, SystemCallError
        nil
      end

      def destination!
        fixes = @plan.fetch('fixes')
        raise Error, fixes['reason'] unless fixes['push']
        return fixes if @plan['head'] == @head

        raise Error, "The PR head is #{@plan['head']}, not #{@head}; reread and build the fix on the live head."
      end

      def on_branch!(branch, fixes)
        unless branch.branch == fixes['branch']
          raise Error, "Check out the PR branch #{fixes['branch']} under its own name; #{branch.branch} is checked out."
        end

        url = branch.destination.url # refused when any setting would send the push elsewhere
        return if @names.call(url, fixes['repository'])

        raise Error, "origin pushes to #{BranchHead.redact(url)}, not github.com/#{fixes['repository']}."
      end

      # The branch's accepted head must be the head the finish read, which is also what the remote holds now.
      # A first push accepts it here; accept refuses a local branch that lacks it.
      def accepted!(branch)
        state = branch.check
        state = branch.accept(@head) if state['state'] == 'unrecorded' && state['live'] == @head
        return state['local'] if state['state'] == 'unchanged' && state['accepted'] == @head

        raise Error, "origin/#{state['branch']} is #{state['state']}: accepted #{state['accepted'] || 'none'}, live " \
                     "#{state['live'] || 'none'}; the fix must build on #{@head}. #{state['guidance']}"
      end
    end
  end
end
