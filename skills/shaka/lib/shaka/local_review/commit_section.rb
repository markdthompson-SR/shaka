# frozen_string_literal: true

require_relative 'triage'

module Shaka
  # One reviewed commit's collapsed evidence: its subject, coverage summary, and original reports.
  class LocalReviewCommitSection
    def initialize(rounds, subject, links)
      @rounds = rounds
      @subject = subject
      @links = links
    end

    attr_reader :rounds

    def head = @rounds.first.head

    # The commit, labeled when these rounds re-reviewed it after a settings change.
    def link = "#{@links.commit(head)}#{@rounds.first.label}"

    def summaries = [summary, *@rounds.map(&:summary)]

    def to_s
      ["<details>\n<summary>#{summary}</summary>", "**Commit:** #{@links.commit(head)} #{@subject.call(head)}",
       coverage_reports, *LocalReviewTriage.details(@rounds), '</details>'].join("\n\n")
    end

    private

    def summary
      count = @rounds.sum { |round| round.findings.size }
      reviewers = @rounds.map(&:reviewer).join(', ')
      PublicationText.summary_text("Commit #{head[0, 7]}#{@rounds.first.label} · #{reviewers} · " \
                                   "#{count} #{count == 1 ? 'finding' : 'findings'}", 'commit summary')
    end

    def coverage_reports
      lines = @rounds.map do |round|
        value = round.value('coverage') || 'UNKNOWN; inspect the original report for limitations.'
        "- #{round.reviewer}: #{value}"
      end
      "**Review coverage:**\n\n#{lines.join("\n")}"
    end
  end
end
