# frozen_string_literal: true

require_relative 'error'
require_relative 'merge_description_gate'
require_relative 'merge_hold'

module Shaka
  # The commit and branch a merge run is allowed to land, named before any gate is read.
  #
  # A merge can reach the wrong branch two ways, and neither implies the other. The pull
  # request may never have targeted the branch the change was validated against, because it
  # was retargeted before this run or because a stated base was never applied to a pull
  # request the task adopted. Or its target may move while this run reads gates. Both live
  # here so neither can be dropped without the other being obvious. A head past the size limits,
  # or one the risk gate holds, also needs a human to confirm it before an agent may land it. A
  # maintainer's hold label stops it outright, on every read up to submission.
  class MergeTarget
    # The gate a merge runs under without one: a person merging on Ask, or a test of another gate. The CLI
    # always passes MergeRiskGate.
    module Ungated
      def self.verify!(_github, _head) = nil
    end

    # The branch the change was validated against.
    attr_reader :base

    def self.required!(head, base, limits, risk_gate = nil, hold = nil)
      raise Error, 'Expected a full commit SHA' unless head.is_a?(String) && head.match?(/\A[0-9a-f]{40}\z/)
      unless base.is_a?(String) && !base.strip.empty?
        raise Error, 'Expected the base branch the change was validated against'
      end

      new(head, base, limits, risk_gate || Ungated, hold || MergeHold.new)
    end

    def self.verify_same_branch!(before, after)
      keys = %w[headRefOid headRefName headRepository baseRefName]
      return if before.values_at(*keys) == after.values_at(*keys)

      raise Error, 'PR head or base changed while verifying required labels.'
    end

    def initialize(head, base, limits, risk_gate, hold)
      @head = head
      @base = base
      @limits = limits
      @risk_gate = risk_gate
      @hold = hold
    end

    def validated!(pull, github)
      @hold.verify!(pull)
      verify_base!(pull)
      gates!(pull, github)
    end

    def verify_identity!(pull)
      raise Error, 'PR head changed; refresh verification and walkthrough' unless pull['headRefOid'] == @head
      raise Error, 'PR must be open and not a draft; mark a draft ready for review with `gh pr ready` first' unless
        pull['state'] == 'OPEN' && pull['isDraft'] == false

      MergeDescriptionGate.verify!(pull['body'])
      raise Error, 'GitHub PR identity is missing' unless nonempty_string?(pull['id'])
      raise Error, 'GitHub PR base is missing' unless nonempty_string?(pull['baseRefName'])
    end

    # The size and changed files are rechecked so what gates submission comes from the last read;
    # a rewritten base can change the diff without moving the head.
    def unchanged!(initial, current, github)
      @hold.verify!(current)
      unless current['baseRefName'] == initial['baseRefName']
        raise Error, 'PR base changed; refresh verification and walkthrough'
      end

      gates!(current, github)
    end

    def verify_hold_and_limits!(pull)
      @hold.verify!(pull)
      verify_base!(pull)
      @limits.verify!(pull, @head)
    end

    private

    def nonempty_string?(value) = value.is_a?(String) && !value.empty?

    def verify_base!(pull)
      return if pull['baseRefName'] == @base

      raise Error, "PR targets #{pull['baseRefName'].inspect}, not the validated base #{@base.inspect}"
    end

    # One confirmation passes both gates, so a refusal names every reason the user would be confirming.
    def gates!(pull, github)
      reasons = [-> { @limits.verify!(pull, @head) }, -> { @risk_gate.verify!(github, @head) }].filter_map do |gate|
        gate.call
        nil
      rescue Error => e
        e.message
      end
      raise Error, reasons.join(' Also: ') unless reasons.empty?
    end
  end
end
