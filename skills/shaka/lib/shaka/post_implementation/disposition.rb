# frozen_string_literal: true

require_relative '../post_implementation_report'
require_relative 'publication'

module Shaka
  # The task owner's shipping recommendation, separate from the reviewer's verification.
  module PostImplementationDisposition
    RECOMMENDATIONS = PostImplementationReport::RECOMMENDATIONS
    SIMPLIFY = 'Simplify/reframe'
    # One plain line, so a decision cannot hide or imitate the rest of the published comment.
    DECISION_FORMAT = /[\r\n<`]/

    module_function

    def read(content, head:, report:)
      validate(content, head:)
      accepted = accepted_concerns(content, report)
      override = verdict_override(content, report)
      raise Error, 'Merge disposition cannot override a blocking conclusion or unresolved concerns' if
        merge?(content) && !ready?(report, accepted, override)

      awaiting!(content, report)

      fields = content.slice('head', 'recommendation', 'reason', 'next_action').merge('accepted_concerns' => accepted)
      override ? fields.merge('verdict_override' => override) : fields
    end

    def ready?(report, accepted, override)
      remaining = unresolved(report, accepted)
      return true if PostImplementationReport.ready?(report.merge('concerns' => remaining))

      report.fetch('conclusion') == SIMPLIFY && remaining.empty? && !override.nil?
    end

    # Checks that a maintainer override decision is present only when Merge overrides Simplify/reframe.
    def verdict_override(content, report)
      return unless content.key?('verdict_override') && !content['verdict_override'].nil?

      decision = content['verdict_override']
      raise Error, 'PR disposition verdict_override only applies to Merge over a Simplify/reframe verdict' unless
        merge?(content) && report.fetch('conclusion') == SIMPLIFY
      raise Error, 'PR disposition verdict_override must be a one-line decision without < or `' unless
        one_line_decision?(decision)

      decision
    end

    # Checks that each acceptance names one listed concern and records a decision, not who decided.
    def accepted_concerns(content, report)
      entries = content.fetch('accepted_concerns', [])
      raise Error, 'PR disposition accepted_concerns needs each concern and a one-line decision without < or `' unless
        entries.is_a?(Array) && entries.all? { |entry| acceptance?(entry) }

      listed_once!(entries.map { |entry| entry['concern'] }, report)
      entries.map { |entry| entry.slice('concern', 'decision') }
    end

    def listed_once!(names, report)
      raise Error, 'PR disposition accepts a concern the checkpoint report does not list, or lists one twice' unless
        names.uniq == names && (names - report.fetch('concerns')).empty?
    end

    def acceptance?(entry)
      entry.is_a?(Hash) && PostImplementationReport.text?(entry['concern']) && one_line_decision?(entry['decision'])
    end

    def one_line_decision?(value) = PostImplementationReport.text?(value) && !value.match?(DECISION_FORMAT)

    # The owner may wait on a question the reviewer never raised, and the waiting banner makes the description
    # list it. A Do not merge verdict leaves no merge for that decision to unlock.
    def awaiting!(content, report)
      return unless awaiting?(content) && report.fetch('conclusion') == 'Do not merge'

      raise Error, "#{PostImplementationReport::AWAITING_DECISION} cannot override a Do not merge verdict; " \
                   'use another recommendation'
    end

    def awaiting?(content) = content['recommendation'] == PostImplementationReport::AWAITING_DECISION

    def unresolved(report, accepted) = report.fetch('concerns') - accepted.map { |entry| entry['concern'] }

    def validate(content, head:)
      raise Error, 'PR disposition must be an object for the verified head' unless
        content.is_a?(Hash) && content['head'] == head
      raise Error, 'PR disposition has an invalid recommendation' unless
        RECOMMENDATIONS.include?(content['recommendation'])

      text_fields!(content)
    end

    # Merge already says what happens next, so its next_action is optional; any other value needs one.
    def text_fields!(content)
      %w[reason next_action].each do |key|
        next if key == 'next_action' && merge?(content) && content[key].nil?

        raise Error, "PR disposition #{key} must be non-empty text" unless
          PostImplementationReport.text?(content[key])
      end
    end

    def merge?(content) = content['recommendation'] == 'Merge'
  end

  # Publishes an owner decision through the existing checkpoint and readiness attestation.
  class PostImplementationDispositionPublication < PostImplementationPublication
    private

    def completed_body
      report = @report = PostImplementationReport.read(@result.fetch('report'), head: @head)
      disposition = @owner = PostImplementationDisposition.read(@result['disposition'], head: @head, report:)
      @state = PostImplementationDisposition.merge?(disposition) ? 'ready' : 'blocked'
      @summary = disposition.fetch('reason')
      verification = report.fetch('summary', report.fetch('reasons').first)
      ["## Recommendation: #{disposition.fetch('recommendation')}", @summary, *next_line(disposition),
       evidence_lines(report, disposition), checks(report),
       supporting_analysis(report, verification, lead: "Reviewer summary: #{verification}")].join("\n\n")
    end

    def next_line(disposition)
      disposition['next_action'] ? ["**Next:** #{disposition['next_action']}"] : []
    end

    # The owner's reason leads, so the visible verdict states only the conclusion and any open concerns.
    # The hidden disposition line, rendered above the attestation, lets a description read this recommendation.
    def evidence_lines(report, disposition)
      accepted = disposition.fetch('accepted_concerns')
      @disposition_line = PostImplementationEvidence.disposition(disposition.fetch('recommendation'))
      open = report.merge('concerns' => PostImplementationDisposition.unresolved(report, accepted))
      [verdict(open, nil), *override_section(report, disposition['verdict_override']),
       *accepted_section(accepted)].join("\n\n")
    end

    def override_section(report, decision)
      return [] unless decision

      ['**Verdict override recorded by the maintainer:** ' \
       "Ruby checked that a decision is recorded, not who made it.\n\n" \
       "- #{report.fetch('conclusion')} — Decision: #{decision}"]
    end

    def accepted_section(accepted)
      return [] if accepted.empty?

      items = accepted.map { |entry| "- #{entry['concern']} — Decision: #{entry['decision']}" }
      ['**Concerns recorded as accepted by the maintainer:** ' \
       "Ruby checked that each records a decision, not who made it.\n\n#{items.join("\n")}"]
    end

    def incomplete_body
      raise Error, 'PR disposition requires completed verification; publish the execution result first'
    end
  end
end
