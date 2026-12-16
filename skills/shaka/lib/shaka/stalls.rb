# frozen_string_literal: true

require 'cgi'
require 'time'
require_relative 'handoff/wip_note'
require_relative 'packaged_text'

module Shaka
  # Finds open agent PRs whose owning agent went quiet, as Activity reads it, while WIP Details still says
  # the agent is working.
  class Stalls
    # Outside the shaka:reply namespace, so no `shaka reply --key` comment can be taken for an alert or the reverse.
    ALERT_MARK = '<!-- shaka:stall-alert -->'
    # Only these documented stops say the agent should still be working, or that its session ended.
    ACTIVE = %w[running interrupted].freeze
    # Documented deliberate stops: a person acts next, and the PR's label already says so.
    WAITING = ['awaiting merge approval', 'awaiting answer', 'paused'].freeze
    SETTLED = %w[none UNKNOWN].freeze
    SUMMARY = %r{<summary\b[^>]*>(.*?)</summary\s*>}im

    # The comment text for a flagged PR and for one the check no longer flags.
    module Alert
      CLEARED = '<!-- shaka:stall-cleared -->'
      CAUSES = { 'unfinished_work_recorded' => 'WIP Details lists unfinished work',
                 'interrupted' => 'the agent session was interrupted', 'unknown' => 'UNKNOWN' }.freeze

      module_function

      # Holds no elapsed time, so a later run with the same evidence renders the same text and writes nothing.
      # Holds only values the check computes: whoever last edited the description cannot write words into a
      # comment posted under the caller's account.
      def stalled(alert)
        PackagedText.render('stall-alert.md', threshold: alert['threshold_hours'], since: alert['quiet_since'],
                                              stopped: alert['stopped_because'],
                                              cause: CAUSES.fetch(alert['likely_cause']))
      end

      # Says only what the scan knows: activity after the alert, or a recorded wait, which may not be the agent's.
      def cleared(now)
        "#{CLEARED}\n**Stall check:** the stall reported here ended; activity or a recorded wait followed it " \
          "(checked #{now.utc.iso8601})."
      end
    end

    # Why the scan does not judge a PR, or nil for one it does. A fork's author writes its description, so
    # its free text never reaches an alert posted as the maintainer.
    def self.skip_reason(pull)
      return 'fork' if pull['isCrossRepository']
      return 'no_wip_details' unless Handoff::WipNote.value(pull['body'], 'owner') && single_note?(pull['body'])

      stopped = Handoff::WipNote.value(pull['body'], 'stopped_because').to_s
      return if ACTIVE.include?(stopped)

      WAITING.include?(stopped) ? 'waiting' : 'unrecognized_stop'
    end

    # Two notes can disagree, and the reader takes the first, so the check judges only a body with one.
    # Headings are counted, not whole notes, so a damaged note cannot swallow the next one. The reader reads
    # only the field rows; after them the publisher writes only a collection line and a metadata comment, which
    # hold no pipe. So any pipe after the fields, a row or a whole second table, makes the note unreadable.
    def self.single_note?(body)
      region = Publishing.managed_region(body.to_s.gsub("\r\n", "\n")).to_s
      # A summary counts when its letters spell WIP Details, so no second note hides behind markup, and an
      # unrelated section such as "Swipe details" does not count.
      headings = region.scan(SUMMARY).count { |(text)| note_heading?(text) }
      return false unless headings == 1

      Handoff::WipNote.extract(body).to_s.lines.drop(2 + WipDetails::FIELDS.size).none? { it.include?('|') }
    end

    # Only the letters count, after tags and named entities go and numeric ones are decoded, so spacing,
    # markup, or an invisible character between or inside the words does not hide a note. Lookalike letters
    # from other alphabets are not caught; a person with write access would have to type them.
    def self.note_heading?(text)
      shown = CGI.unescapeHTML(text.gsub(/<[^>]+>/, '')).gsub(/&[a-z][a-z0-9]*;/i, '')
      shown.downcase.gsub(/[^a-z]/, '') == WipDetails::SUMMARY.downcase.delete(' ')
    end

    def initialize(now:, quiet_hours:, check_wait_hours:, activity: Activity.new)
      @now = now
      @quiet_hours = quiet_hours
      @check_wait_hours = check_wait_hours
      @activity = activity
    end

    # Returns the report. With a poster, also hands each confirmed stall its alert text, and each PR it may clear
    # nil, so the poster can write the alert or clear one it posted earlier.
    # A Stopped because value outside the documented set is listed, never alerted on: agents write
    # free text there, and most of it names a wait for a person.
    def call(pulls, poster: nil)
      reasons = pulls.to_h { [it, self.class.skip_reason(it)] }
      errors = []
      stalled = pulls.filter_map do |pull|
        alert = check(pull) unless reasons[pull]
        post(poster, pull, alert, errors) if poster && postable?(pull, reasons[pull], alert)
        alert
      end
      summary(pulls, stalled, reasons).merge(poster ? { 'post_errors' => errors } : {})
    end

    private

    def summary(pulls, stalled, reasons)
      { 'checked_at' => @now.utc.iso8601, 'checked' => pulls.size, 'stalled' => stalled,
        'skipped' => reasons.values.compact.tally, 'unrecognized_stops' => unrecognized(reasons) }
    end

    # A confirmed stall reaches the poster with its alert, and an uncertain one not at all. Clearing needs
    # positive evidence: a readable note recording a deliberate wait, or agent activity newer than the
    # alert. A higher threshold alone never clears one. A fork, a missing or unreadable note, or a stop the
    # check cannot read never reaches the poster, so an alert posted earlier stays; a failed parse cannot tell
    # a removed note from a damaged one.
    def postable?(pull, reason, alert)
      return confirmed?(alert) if alert
      return false unless reason.nil? || reason == 'waiting'

      marked = alert_times(pull)
      return reason == 'waiting' || @activity.since(pull) > marked.max if marked.any?

      # An alert on an unread page has no time to compare, so only a wait sends the poster's own listing to look.
      reason == 'waiting' && pull['commentsIncomplete'] == true
    end

    # The publisher looks only in the conversation, so a marker quoted in a review thread is not an alert.
    # Only this account's own alert counts, as GitHub reports it, so no other comment can hold it in place.
    def alert_times(pull)
      Array(pull.dig('comments', 'nodes')).filter_map do |comment|
        next if comment['outsideConversation'] || !comment['viewerDidAuthor']

        # A cleared alert needs nothing more, so it never sends the poster to look again.
        body = comment['body'].to_s
        next unless body.start_with?(ALERT_MARK) && !body.start_with?("#{ALERT_MARK}\n#{Alert::CLEARED}")

        Time.iso8601(comment.values_at('lastEditedAt', 'createdAt').compact.max)
      end
    end

    def confirmed?(alert) = alert && alert['evidence_incomplete'].nil?

    # A stall that began after this account's last alert is a new one, so the poster posts it anew.
    def fresh?(pull, alert)
      latest = alert_times(pull).max
      !latest.nil? && Time.iso8601(alert['quiet_since']) > latest
    end

    # One PR's failed write must not keep the rest of the repository from its alerts.
    def post(poster, pull, alert, errors)
      stalled = (Alert.stalled(alert) if confirmed?(alert))
      poster.call(pull['number'], stalled, Alert.cleared(@now), !stalled.nil? && fresh?(pull, alert))
    rescue Error => e
      errors << { 'number' => pull['number'], 'error' => e.message.gsub(/[\r\n]+/, ' ') }
    end

    def unrecognized(reasons)
      reasons.filter_map do |pull, reason|
        next unless reason == 'unrecognized_stop'

        { 'number' => pull['number'], 'stopped_because' => wip(pull, 'stopped_because') }
      end
    end

    def check(pull)
      since = @activity.since(pull)
      threshold = @activity.pending_checks?(pull) ? @check_wait_hours : @quiet_hours
      return if hours_since(since) < threshold

      # Past the threshold even counting activity the scan could not attribute, the stall is certain.
      possible = @activity.latest_possible(pull)
      certain = possible && hours_since(possible) >= threshold
      report(pull, since:, threshold:).merge('evidence_incomplete' => (@activity.hidden_reason(pull) unless certain))
    end

    def hours_since(time) = (@now - time) / 3600.0

    def report(pull, since:, threshold:)
      fields = %w[owner stopped_because state next_action unfinished_work].to_h { [it, wip(pull, it)] }
      { 'number' => pull['number'], 'url' => pull['url'], 'quiet_since' => since.utc.iso8601,
        'quiet_hours' => hours_since(since).floor(1), 'threshold_hours' => threshold,
        'likely_cause' => likely_cause(fields['stopped_because'], fields['unfinished_work']) }.merge(fields)
    end

    # Only what the note records: unfinished work it lists may be unpushed commits, files, or a stash.
    def likely_cause(stopped, unfinished)
      return stopped if stopped == 'interrupted'
      return 'unfinished_work_recorded' unless unfinished.nil? || SETTLED.include?(unfinished)

      'unknown'
    end

    def wip(pull, field) = Handoff::WipNote.value(pull['body'], field)
  end
end

require_relative 'stalls/activity'
