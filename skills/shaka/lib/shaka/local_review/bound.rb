# frozen_string_literal: true

require_relative 'summary'
require_relative '../packaged_text'
require_relative '../repository_config/review_schema'

module Shaka
  # Shows non-convergence outside the collapsed reports and supplies a maintainer's next prompt.
  class LocalReviewBound
    def self.for_report(rounds, content, budget:)
      cap = RepositoryConfig::ReviewLimit.from(content)
      new(rounds, cap, budget:, failed_starts: content['failed_review_starts'],
                       known_cap: budget || content.key?('local_max_rounds'))
    end

    def initialize(rounds, max_rounds, budget: nil, failed_starts: nil, known_cap: true)
      @rounds = rounds
      @max_rounds = max_rounds
      @budget = budget
      @failed_starts = failed_starts.is_a?(Integer) ? [failed_starts, 0].max : 0
      @known_cap = known_cap
    end

    def lines
      return [] unless exhausted? && !unresolved.empty?

      ['## Loop bound reached', "Local review reached the #{cap} with unresolved defects:",
       unresolved.map { |finding| defect_line(finding) }.join("\n"), prompt(unresolved)]
    end

    def progress
      source = 'Using the shipped default since the report has no recorded cap. The ' unless @known_cap
      ["**Commits reviewed:** #{reviewed_commits} · **Reviewer starts:** #{start_count} (#{@rounds.size} completed)",
       "**Cap outcome:** #{source}#{outcome}"]
    end

    private

    def reviewed_commits = @rounds.map(&:head).uniq.size

    def start_count = "at least #{@rounds.size + @failed_starts}"

    def outcome
      if exhausted?
        "#{cap_label} was reached with #{defect_count}."
      elsif @budget
        'task execution budget has slots remaining.'
      else
        "#{cap_label} has room for more reviewed commits."
      end
    end

    def unresolved = @unresolved ||= LocalReviewSummary.new(@rounds).unresolved_defects

    def defect_count
      count = unresolved.size
      return 'no unresolved defects recorded' if count.zero?

      "#{count} unresolved #{count == 1 ? 'defect' : 'defects'}"
    end

    def exhausted?
      @budget ? @budget.fetch('used') >= @budget.fetch('limit') : reviewed_commits >= @max_rounds
    end

    def cap_name = @budget ? 'task execution budget' : 'round cap'

    def cap = "#{cap_name} (#{@budget ? @budget.fetch('limit') : @max_rounds})"

    def cap_label
      return cap_name if @budget

      "#{cap_name} (#{@max_rounds} #{@max_rounds == 1 ? 'commit' : 'commits'})"
    end

    def defect_line(finding)
      appearances = appearances(finding.id)
      numbers = appearances.map { |_, index| index + 1 }.join(', ')
      line = "- `#{finding.id}`: #{finding.summary} — rounds #{numbers}"
      returned?(appearances, finding.id) ? "#{line} · **returned after being marked fixed**" : line
    end

    def appearances(id)
      @rounds.each_with_index.select { |round, _| round.findings.any? { |item| item.id == id } }
    end

    def returned?(appearances, id)
      appearances[0...-1].any? do |round, _|
        round.findings.any? { |item| item.id == id && item.fixed? }
      end
    end

    def prompt(unresolved)
      defects = unresolved.map { |finding| "#{finding.id}: #{finding.summary}" }.join('; ')
      PackagedText.render('review-reassessment-prompt.md', cap_name:, defects:).gsub("\r\n", "\n").chomp
    end
  end
end
