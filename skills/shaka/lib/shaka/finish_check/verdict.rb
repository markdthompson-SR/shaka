# frozen_string_literal: true

require_relative '../merge_description_gate'
require_relative '../post_implementation/evidence'
require_relative '../publication/managed_region'
require_relative '../handoff/wip_note'

module Shaka
  class FinishCheck
    # Decides one PR's shaka/evidence status from data already read; FinishCheck extends it.
    module Verdict
      # The first skip line's reason that has a letter or digit; invisible characters alone are no reason.
      # Only a visible line counts, so an example in an HTML comment, such as a PR template's, or in a
      # code fence never skips.
      def skip_reason(body)
        visible_lines(body).join("\n").scan(OVERRIDE).flatten.find { it.match?(/[\p{L}\p{N}]/) }
      end

      # The body's lines outside HTML comments and code fences. A line that opens, closes, or holds a
      # comment counts as hidden too.
      def visible_lines(body)
        state = { fence: nil, comment: false }
        body.each_line(chomp: true).reject { |line| hidden_line?(line, state) }
      end

      def hidden_line?(line, state)
        if (fence = state[:fence])
          state[:fence] = nil if fence_closes?(line, fence)
          return true
        end
        # A fence opener wins over comment markers in its info string.
        return true if !state[:comment] && (state[:fence] = line[/\A {0,3}(`{3,}|~{3,})/, 1])

        hidden = state[:comment] || line.include?('<!--')
        state[:comment] = comment_open_after?(line, state[:comment])
        hidden
      end

      # A fence closes on a run of its own character at least as long as the one that opened it.
      def fence_closes?(line, fence) = line.match?(/\A {0,3}#{Regexp.escape(fence[0])}{#{fence.length},}\s*\z/)

      # Whether a comment is open after this line: its last `<!--` comes after its last `-->`, or it was
      # already open and the line has neither marker.
      def comment_open_after?(line, open)
        opened = line.rindex('<!--')
        closed = line.rindex('-->')
        return open && closed.nil? if opened.nil?

        closed.nil? || opened > closed
      end

      # A PR a Shaka task still owns, shown by WIP Details, resumes that task; a finish would refuse it.
      def finish_prompt(url, body = '')
        Handoff::WipNote.extract(body) ? "/shaka #{url}" : "/shaka Finish #{url}"
      end

      # The status for one PR head. `attested` is the newest counted checkpoint's head and state, or nil.
      def decide(pull, attested:, exempt: [])
        without_finish(pull, exempt) || finished(pull, attested)
      end

      # Success for an exempt author or a same-repository skip line, which need no checkpoint read; otherwise nil.
      def without_finish(pull, exempt)
        override = skip_reason(pull.body)
        if exempt.any? { it.casecmp?(pull.author) }
          status('success', "Exempt: opened by #{pull.author}.", 'exempt')
        elsif override && pull.same_repository
          status('success', "Skipped: #{override}", 'override')
        end
      end

      # Success when a counted checkpoint covers the head and the description region exists; otherwise failure.
      def finished(pull, attested)
        missing = missing(pull, attested)
        return status('success', "Shaka finished #{pull.head[0, 7]}.", 'finished') if missing.empty?

        # What is missing comes first, so shortening for the status cuts the note, never the items.
        items = "#{join_missing(missing)} for #{pull.head[0, 7]}."
        note = skip_reason(pull.body) ? ' Skip line ignored for this PR.' : ''
        failure(items, note, pull).merge('missing' => missing)
      end

      private

      def missing(pull, attested)
        items = [checkpoint_missing(attested, pull.head)].compact
        unless Publishing.managed_region(pull.body)
          append_missing(items, 'No Shaka description', 'no Shaka description')
        end
        append_missing(items, 'Merge warning', 'merge warning') if MergeDescriptionGate.warning_blocker(pull.body)
        append_missing(items, 'Open decisions', 'open decisions') if MergeDescriptionGate.open_decisions?(pull.body)
        items
      end

      def checkpoint_missing(attested, head)
        return 'No checkpoint' if attested.nil?
        return "Stale checkpoint from #{attested['head'][0, 7]}" if attested['head'] != head
        return if PostImplementationEvidence::PASSING.include?(attested['state'])

        "Checkpoint #{attested['state'].tr('_', ' ')}"
      end

      def append_missing(items, first, later) = items << (items.empty? ? first : later)

      def join_missing(items)
        return items.join(' and ') if items.size <= 2

        "#{items[0...-1].join(', ')}, and #{items.last}"
      end

      # Keeps every missing item and a prompt in the status, shortening the note first and falling back to a
      # prompt without the URL when the items need the room; `detail` keeps the whole text for the run summary.
      def failure(items, note, pull)
        full = " Run #{finish_prompt(pull.url, pull.body)}"
        short = Handoff::WipNote.extract(pull.body) ? ' Resume its Shaka task.' : ' Run /shaka Finish on this PR.'
        prompt = items.length + full.length <= DESCRIPTION_LIMIT ? full : short
        message = "#{items}#{note}"
        room = DESCRIPTION_LIMIT - prompt.length
        reason = message.length > room ? "#{message[0, room - 1]}…" : message
        status('failure', "#{reason}#{prompt}", 'missing').merge('detail' => "#{message}#{full}")
      end

      def status(state, description, basis)
        { 'state' => state, 'description' => description[0, DESCRIPTION_LIMIT], 'basis' => basis }
      end
    end
  end
end
