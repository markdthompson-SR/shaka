# frozen_string_literal: true

module Shaka
  # Clears the attention labels once GitHub confirms a merge, so a merged PR stops saying it waits.
  class AttentionAfterMerge
    # attention is the PR's Attention, or nil to leave its labels alone.
    def initialize(attention)
      @attention = attention
    end

    # Adds the clearing outcome to a merge result. A queued PR has not merged yet, so its labels stay.
    def clear(result)
      return result unless @attention

      result.merge('attention_labels' => result['state'] == 'MERGED' ? removed : 'kept_merge_queue')
    end

    private

    # The PR is already merged, so a failure is reported rather than raised: raising would
    # make a confirmed merge look like a failed one.
    def removed
      present = @attention.current
      @attention.call(state: 'none')
      present.empty? ? 'none' : "removed: #{present.join(', ')}"
    rescue StandardError => e
      "failed: #{e.message}"
    end
  end
end
