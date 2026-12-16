# frozen_string_literal: true

require_relative '../review_attestation'
require_relative 'assessments'
require_relative 'attention'
require_relative 'public_triage'
require_relative 'triage_changes'

module Shaka
  # Later judgments affect attention, never the historical review attestation or merge policy.
  class LocalReviewAssessmentView
    def initialize(content, displayed_rounds: nil, links: nil)
      @links = links
      @history = LocalReviewAssessments.new(content)
      @rounds = displayed_rounds || content.fetch('rounds')
    end

    def attention?(id) = @history.attention?(id)

    def summary(rounds, links, total)
      outcome = LocalReviewAttention.new(rounds, links, assessments: self).visible.first
      [total, outcome, *unavailable].join("\n\n")
    end

    def status(id)
      return 'Needs decision: conflicting assessments' if @history.conflict?(id)
      return 'Evidence unavailable: assessment reference' if @history.for_finding(id).any? do |entry|
        !@history.available?(entry)
      end

      'Later assessment needs attention'
    end

    def visible(id)
      @history.for_finding(id).map do |entry|
        values = visible_values(entry.data)
        "#{literal(entry.id)} #{literal(values)} — #{literal(entry.data.fetch('rationale'))}"
      end.join(' · ')
    end

    # Later assessments, then triage changes: the history the main comment shortens only to fit.
    def history
      [assessments, LocalReviewTriageChanges.new(@rounds, @links).section].compact
    end

    def unavailable
      @history.active.filter_map do |entry|
        next if @history.available?(entry)

        "**Assessment reference unavailable:** #{literal(entry.id)} refers to #{literal(entry.finding)}; " \
          'recover or correct its finding/recommendation mapping.'
      end
    end

    def triage_attribution
      lines = @rounds.flat_map do |round|
        round.fetch('findings', []).filter_map do |finding|
          next unless finding['by']

          actor_line(round, finding)
        end
      end
      lines.empty? ? [] : ['### Triage attribution', *lines]
    end

    private

    def assessments
      return if @history.entries.empty?

      entries = @history.entries.map do |entry|
        LocalReviewHistoryEntry.new(detail(entry), detail(entry, short: true), entry.data['recorded_at'])
      end
      LocalReviewHistorySection.new('### Later assessments', 'assessments', entries)
    end

    def visible_values(data)
      values = data.slice('problem', 'remedy', 'implementation', 'attention')
                   .map { |key, value| "#{key}: #{value}" }
      action = data['action']
      values << "action: #{action.fetch('taken')}" if action
      values << "action attribution: #{action['attribution']}" if action&.key?('attribution')
      values.join(', ')
    end

    def actor_line(round, finding)
      by = finding['by']
      LocalReviewAssessment.actor!(by) if by
      actor = by ? "#{by.fetch('name')} (#{by.fetch('role')})" : 'UNKNOWN'
      "- #{literal(finding.fetch('id'))} · #{literal(ReviewAttestation.label(round.fetch('reviewer')))}: " \
        "triaged by #{literal(actor)} at #{literal(finding.fetch('recorded_at', 'UNKNOWN'))}"
    end

    def detail(entry, short: false)
      state = @history.active.include?(entry) ? 'current' : 'superseded'
      state += '; reference unavailable' unless @history.historically_available?(entry)
      # Every recorded field stays, as literal text that Markdown cannot act on.
      data = short ? entry.data.slice(*LocalReviewAssessment::CHOICES.keys) : entry.data
      values = data.map { |key, value| "#{key}: #{LocalReviewPublicTriage.code(value)}" }.join('; ')
      values += '; other fields stay in the private ledger' if short
      "- #{literal(entry.id)} · #{state}: #{values}"
    end

    def literal(value) = LocalReviewPublicTriage.literal(value)
  end
end
