# frozen_string_literal: true

require_relative '../review_attestation'
require_relative 'public_triage'

module Shaka
  # Renders each superseded triage record as one line: when and by whom it was recorded, and each
  # field that changed after it. The private ledger keeps every record in full.
  class LocalReviewTriageChanges
    # A line shortened to fit the comment keeps these one-word values and names the rest.
    SHORT = %w[class disposition].freeze

    def initialize(rounds, links)
      @rounds = rounds
      @links = links
    end

    def section
      entries = @rounds.flat_map do |round|
        LocalReviewPublicTriage.changes(LocalReviewBundle.earlier_findings(round), round.fetch('findings', []))
                               .map do |*change, time|
          LocalReviewHistoryEntry.new(line(round, *change), line(round, *change, short: true), time)
        end
      end
      LocalReviewHistorySection.new('### Triage changes', 'triage changes', entries) unless entries.empty?
    end

    private

    def line(round, old, new, fields, short: false)
      head = round.fetch('head')
      commit = @links ? @links.commit(head) : head[0, 7]
      shown = short ? fields & SHORT : fields
      reviewer = ReviewAttestation.label(round.fetch('reviewer'))
      "- #{literal(old.fetch('id'))} · #{literal(reviewer)} · #{commit}#{recorded(old)}: " \
        "#{body(old, new, fields, shown)}#{withheld(old)}"
    end

    def body(old, new, fields, shown)
      rest = fields - shown
      return differences(old, new, shown) if rest.empty?

      named = "changed: #{rest.join(', ')} (values in the private ledger)"
      shown.empty? ? named : "#{differences(old, new, shown)}; also #{named}"
    end

    def recorded(old)
      values = [old['recorded_at'], old['by']].compact.map { |value| literal(LocalReviewPublicTriage.text(value)) }
      values.empty? ? '' : " · was recorded #{values.join(' by ')}"
    end

    # An absent value reads (none), outside any code span, so it differs from the text none.
    def differences(old, new, fields)
      return "disposition: #{quoted(old['disposition'])} → absent from the next triage" unless new
      return 'recorded again with no change' if fields.empty?

      fields.map { |key| "#{key}: #{quoted(old[key])} → #{quoted(new[key])}" }.join('; ')
    end

    def withheld(old) = old['unpublished_metadata'] ? ' · some earlier fields stay in the private ledger' : ''

    def quoted(value) = value.nil? ? '(none)' : LocalReviewPublicTriage.code(value)

    def literal(value) = LocalReviewPublicTriage.literal(value)
  end
end
