# frozen_string_literal: true

require_relative '../stalls'

module Shaka
  # Reopened here so the stall alert stays outside publication/: it reuses Publishing's keyed lookup,
  # which pages through every comment and matches only this account's own.
  class GitHub
    # Keeps this account's one stall alert on a pull request.
    module StallAlert
      # Writes `stalled` text, or, with nil, replaces this account's uncleared alert with `cleared` text.
      # Text identical to the stored alert is not written again. A stall after a cleared alert gets a new
      # comment, since GitHub notifies no one of an edit.
      # `fresh` marks a stall that began after the stored alert: that alert is marked cleared, since its
      # stall ended, and the new one gets its own comment.
      def stall_alert(stalled:, cleared:, fresh: false)
        mark = Stalls::ALERT_MARK
        existing = current_alert(mark, cleared, fresh)
        return if stalled.nil? && existing.nil?

        content = "#{mark}\n#{publishable(stalled || cleared)}"
        return existing if existing&.fetch('body', nil) == content

        write_alert(existing, content)
      end

      private

      # A cleared alert is finished: nothing clears it again, and a new stall gets its own comment.
      def stored_alert(mark)
        existing = own_stall_alert(mark)
        existing unless existing.to_h['body'].to_s.start_with?("#{mark}\n#{Stalls::Alert::CLEARED}")
      end

      def current_alert(mark, cleared, fresh)
        existing = stored_alert(mark)
        return existing unless fresh && existing

        write_alert(existing, "#{mark}\n#{publishable(cleared)}")
        nil
      end

      def write_alert(existing, content)
        verify_rendering(content)
        confirmed(write_reply(existing, content, nil), content)
      end

      # The newest, so a stall that follows a cleared alert is the one later runs update.
      def own_stall_alert(mark)
        account = viewer
        replies(nil).reverse.find { |comment| ours?(comment, mark, account) }
      end
    end

    include StallAlert
  end
end
