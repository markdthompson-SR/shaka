# frozen_string_literal: true

require_relative '../error'
require_relative '../merge_hold'
require_relative '../merge_limits'

module Shaka
  # Shows additional reasons Auto would hold a ready PR when the repository uses Ask.
  module AutoMergePreview
    module_function

    def line(seam, pull, verdict: nil)
      return unless seam&.merge&.fetch('preference') == 'ask'

      reasons = [label_hold(seam, pull), limits_hold(seam, pull), verdict_hold(verdict)].compact
      return if reasons.empty?

      reasons.map { |reason| "- #{reason}." }.join("\n")
    end

    def verdict_hold(verdict)
      case verdict
      when 'inadequate' then 'The reviewer found the verification inadequate'
      when 'cannot judge' then 'The reviewer could not judge the verification'
      end
    end

    def label_hold(seam, pull)
      hold = MergeHold.from(seam)
      return unless hold.label(hold.names(pull))

      "A hold label blocks automatic merging. Check the PR's labels"
    rescue Error
      'Shaka could not read its labels from GitHub'
    end

    def limits_hold(seam, pull)
      exceeded = MergeLimits.new(seam.merge.fetch('limits')).exceeded(pull)
      "This PR exceeds `merge.limits` (#{exceeded.join(', ')})" unless exceeded.empty?
    rescue Error
      'Shaka could not read its size from GitHub'
    end
  end
end
