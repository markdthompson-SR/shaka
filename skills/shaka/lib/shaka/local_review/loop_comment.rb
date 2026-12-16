# frozen_string_literal: true

require_relative 'comment'
require_relative 'attention'
require_relative 'comment_part'
require_relative 'commit_section'
require_relative 'public_triage'
require_relative 'setup_notices'

module Shaka
  # The whole review loop in one comment: the current outcome once, a row per reviewed commit, one
  # disclosure for findings and execution metadata, and each commit's reports collapsed beneath it.
  # When GitHub's size limit cannot hold every report, the oldest commits' reports move into
  # continuation comments; each comment closes with its newest round's attestation, where `merge` reads it.
  class LocalReviewLoopComment < LocalReviewComment
    LIMIT = 65_536
    # Cleanup wraps a continuation in an archive disclosure, so it must fit with room to spare.
    ARCHIVE_ROOM = 2_000
    ARCHIVE_LIMIT = LIMIT - ARCHIVE_ROOM
    # Keyed by the ledger's first reviewed commit and its identity, so the same loop republishes in
    # place while a fresh ledger gets its own comment, even from the same commit. A ledger written
    # before identities existed, or a host review's content file, falls back to its first report.
    LOOP_KEY = 'local-review-loop'
    LEDGER_ID = /\A[0-9a-f]{12}\z/
    FINDINGS = 'Findings, assessments, and execution metadata'

    def initialize(content, subject: ->(_) { 'Commit subject unavailable.' }, usage_url: nil, **)
      super(content, **)
      @ledger_id = content['id']
      raise Error, 'Local review ledger id must be 12 hexadecimal characters.' unless
        @ledger_id.nil? || @ledger_id.to_s.match?(LEDGER_ID)

      @usage_url = usage_url
      @provider_coverage = content['provider_coverage']
      @commits = @rounds.chunk(&:batch).map { |_, rounds| LocalReviewCommitSection.new(rounds, subject, @links) }
      @attention = LocalReviewAttention.new(@rounds, @links, assessments: @assessment_view)
      @history = @assessment_view.history
    end

    def render = parts.first.body

    # This ledger's reports of one commit, which a comment it replaces must contain.
    def reports(head) = @rounds.select { |round| round.head == head }.map(&:published_report)

    def key = "#{LOOP_KEY}-#{@rounds.first.head[0, 12]}-#{@ledger_id || @rounds.first.report_digest[0, 12]}"

    # The main comment first, keeping the newest commits' reports that fit; the rest follow, oldest first.
    # Moved reports stay whole in those comments, so history lines shorten only when the newest commit's
    # reports alone leave too little room.
    def parts(prior_ledger: nil, archive: nil)
      progress = [*@bound.progress, *prior_ledger]
      (0...@commits.size).each do |moved|
        main = main_part(moved)
        next if main.size > LIMIT && moved < @commits.size - 1

        return [fitted(main, moved, progress, archive).check_size!(LIMIT), *earlier_parts(@commits.take(moved))]
      end
    end

    private

    def fitted(main, moved, progress, measure)
      levels = main.size > LIMIT ? LocalReviewPublicTriage.fit(@history, main.size - LIMIT) : {}
      enriched = main_part(moved, levels, progress:)
      return enriched if enriched.fits_archive?(LIMIT, reserve: ARCHIVE_ROOM, measure:)

      levels.empty? ? main : main_part(moved, levels)
    end

    def main_part(moved, levels = {}, progress: [])
      shown = @commits.drop(moved)
      blocks = [*header(progress), commit_table(continuations(@commits.take(moved))), findings(levels),
                *shown.map(&:to_s), @rounds.last.attestation]
      LocalReviewCommentPart.new(key, "#{blocks.join("\n\n")}\n", @rounds.last.attestation,
                                 [FINDINGS, *shown.flat_map(&:summaries)], reports_of(shown))
    end

    def header(progress)
      [TITLE, reviewers_marker, "**Reviewed revision:** #{@links.commit(@rounds.last.head)}", *@attention.visible,
       *progress, *@assessment_view.unavailable, coverage, usage_link,
       *LocalReviewSetupNotices.lines(final_rounds, @provider_coverage), *fallback_notice,
       *settings_notice, *@bound.lines,
       *LocalReviewBudget.notice(@task_budget, completed: @rounds.size, describe_slots: !progress.empty?)]
    end

    # Helper-written right under the title, where the hosted review reads which providers reviewed
    # this commit; a line a reviewer's report imitates further down does not count.
    def reviewers_marker = ReviewAttestation.marker(@rounds.last.head, final_reviewers)

    def final_rounds = @rounds.select { |round| round.batch == @rounds.last.batch }

    def final_reviewers = final_rounds.map(&:reviewer).uniq { ReviewAttestation.key(it) }

    # Which continuation holds each moved commit section's reports.
    def continuations(moved)
      earlier_groups(moved).each.with_index.with_object({}.compare_by_identity) do |(group, index), notes|
        group.each { |commit| notes[commit] = "reports in earlier comment #{index + 1}" }
      end
    end

    def earlier_parts(moved)
      earlier_groups(moved).map.with_index(1) { |group, index| earlier_part(group, index).check_size!(ARCHIVE_LIMIT) }
    end

    # Packs the oldest commits into as few continuation comments as the limit allows, in ledger order.
    def earlier_groups(moved)
      moved.each_with_object([]) do |commit, groups|
        if groups.empty? || earlier_part(groups.last + [commit], groups.size).size > ARCHIVE_LIMIT
          groups << [commit]
        else
          groups.last << commit
        end
      end
    end

    def earlier_part(group, number)
      attestation = @rounds.reverse.find { |round| round.head == group.last.head }.attestation
      blocks = ["#{TITLE} · earlier commits (#{number})",
                'Reports for earlier reviewed commits. The current outcome and findings are in the main ' \
                'Local Adversarial Review comment.',
                *group.map(&:to_s), attestation]
      LocalReviewCommentPart.new("#{key}-#{number}", "#{blocks.join("\n\n")}\n", attestation,
                                 group.flat_map(&:summaries), reports_of(group))
    end

    def reports_of(commits) = commits.flat_map(&:rounds).map(&:published_report)

    def commit_table(notes)
      rows = @commits.map do |commit|
        findings = commit.rounds.map { |round| "#{round.reviewer}: #{round.finding_count}" }.join(' · ')
        findings += " · #{notes[commit]}" if notes.key?(commit)
        line([commit.link, findings])
      end
      ['**Reviewed commits:**', [line(%w[Commit Findings]), line(%w[--- ---]), *rows].join("\n")].join("\n\n")
    end

    def findings(levels)
      ["<details>\n<summary>#{FINDINGS}</summary>", *@attention.details,
       *@history.flat_map { |section| section.render(levels) }, *@assessment_view.triage_attribution,
       '### Execution metadata', table, '</details>'].join("\n\n")
    end

    def coverage
      groups = final_rounds.group_by { |round| round.value('coverage') || 'UNKNOWN; see evidence.' }
      "**Coverage:** #{groups.map { |text, grouped| "#{grouped.map(&:reviewer).join(', ')}: #{text}" }.join(' · ')}"
    end

    def usage_link
      return 'Usage and attribution: see the PR description.' unless @usage_url

      "[Usage and attribution](#{@usage_url}) in the PR description."
    end
  end
end
