# frozen_string_literal: true

require_relative '../error'
require_relative 'agent_time'
require_relative 'text'
require_relative 'links'
require_relative 'usage_details'
require_relative 'throughput_stats'
require_relative 'timings_details'
require_relative 'provenance'
require_relative 'provenance_history'
require_relative 'provenance_recommendation'
require_relative 'wip_details'
require_relative '../handoff/wip_note'
require_relative 'settings'
require_relative 'steps_besides_merging'
require_relative 'human_comments'
require_relative 'skills_used'
require_relative 'companion_results'
require_relative 'metrics'
require_relative 'missing_values'
require_relative 'intent_verification'
require_relative 'risk_review'
require_relative 'quoted_markers'
require_relative 'raw_html'
require_relative 'template_layout'
require_relative '../publication_sections'

module Shaka
  # Renders the publication surfaces so headings, spacing, tables and details are Ruby's.
  class Publication
    include PublicationMetrics

    # With the pull request being replaced, the provenance history carries forward from its body.
    # Callers pass content as a bare hash, so a keyword here would swallow it; every argument is positional.
    def self.description(content, workflow_version = nil, pull = nil, settings = nil, timeline = nil, # rubocop:disable Metrics/ParameterLists
                         environment: nil, host_name: nil)
      new(content, description: true, workflow_version:, pull:, settings:, timeline:, environment:, host_name:)
        .render(%i[steps intent_verification human_comments evidence metrics],
                lead: %i[lead], closing: %i[credit])
    end

    def self.comment(content) = new(content).render([])

    def self.walkthrough(content, repository = nil)
      "#{new(content).render(%i[sections table details], title: true)}\n" \
        "#{PublicationLinks.walkthrough_footer(content['head'], repository)}\n"
    end

    def initialize(content, description: false, workflow_version: nil, pull: nil, settings: nil, timeline: nil, # rubocop:disable Metrics/ParameterLists
                   environment: nil, host_name: nil)
      raise Error, 'Publication content must be an object.' unless content.is_a?(Hash)

      @content = description ? TimingsDetails.linked(content, timeline) : content
      @description = description
      @workflow_version = workflow_version
      @pull = pull
      @settings = settings || PublicationSettings.new
      # Carried agent time joins here, so a rendering preview shows it too; the running session's comes from the helper.
      @timeline = description ? AgentTime.attach(timeline, pull) : timeline
      @environment = environment
      @host_name = host_name
    end

    # A description leads with the maintainer's decision, so lead parts come before the summary.
    # Only a description names its summary, because there the decision line stands above it.
    def render(parts, title: false, lead: [], closing: [])
      blocks = [*opening, *('# Code Walkthrough' if title), *lead.flat_map { send(it) }]
      summary = PublicationText.required(@content['summary'], 'summary')
      body = [@description ? "## Summary\n\n#{summary}" : summary, *parts.flat_map { send(it) }]
      output = "#{[*blocks, *arranged(body), *closing.flat_map { send(it) }].join("\n\n")}\n"
      QuotedMarkers.refuse!(@content) if @description
      RawHtml.refuse!(@content)
      output
    end

    private

    # A description's own sections come as data with their headings, so the pull request template can order them
    # around Shaka's without reading Markdown. Other posts keep their order.
    def arranged(body) = @description ? TemplateLayout.arrange(body, supplied, @settings.template_headings) : body

    # Each supplied section beside its rendered block; rendering validates the list first.
    def supplied = Array(@content['sections']).zip(sections)

    # The spend follows the model line, before an optional publisher note; the intervals sit in Timings.
    def opening
      return [PublicationText.publisher_identity(@content)] unless @description

      [PublicationText.description_identity(@content).sub(/\A.*/) { "#{it}#{ThroughputStats.header(throughput)}" }]
    end

    # Only a description is rendered with its pull request, so only a description lists what people wrote.
    def sections = PublicationSections.render(@content)

    def human_comments = HumanComments.for(@content, @pull, @settings)

    # Missing settings are stated after the decision and links, which stay first.
    def lead = [*PublicationLinks.lead(@content, @pull, decisions, @settings), *@settings.missing_lines]

    def decisions = PublicationSections.decisions(@content['decisions'])

    # The steps besides merging sit right under the summary so a reader cannot miss them.
    def steps = StepsBesidesMerging.render(@content)

    # The Task line names the prompt after the agent that wrote the description.
    def task_line = ExecutionProvenance.new(provenance_spec, pull: @pull).line(@content.dig('identity', 'agent'))

    def credit = PublicationLinks.credit(@settings)

    # Keep review guidance between the purpose and its proof.
    def intent_verification
      intent, verification = IntentVerification.render(@content, @settings.verdict, @pull,
                                                       task: task_line, **@settings.verification_context)
      [intent, *RiskReview.render(@content, @pull), verification]
    end

    # The Validation and review line stays under Verification only. An unfinished draft with no
    # checks, table, or details has nothing to fold.
    def evidence
      body = [IntentVerification.evidence(@content.fetch('verification'), @content['wip'].nil? ? (1..3) : (0..3)),
              *table, *details].reject(&:empty?)
      evidence = ({ 'summary' => 'Evidence and limitations', 'body' => body.join("\n\n") } unless body.empty?)
      [evidence, *CompanionResults.for(@content, @pull)].compact.map { details_block(it) }
    end

    # Verification carries the proof, so a table only adds facts that fit no check.
    def table
      return [] if (spec = @content['table']).nil?

      columns = table_columns(spec)
      [[table_line(columns), table_line(['---'] * columns.size), *table_data_rows(spec, columns.size)].join("\n")]
    end

    def table_data_rows(spec, width)
      rows = PublicationText.list(spec['rows'], 'table rows')
      raise Error, 'Publication table must include at least one row.' if rows.empty?

      rows.map { |row| table_row(row, width) }
    end

    def table_columns(spec)
      columns = spec.is_a?(Hash) ? PublicationText.list(spec['columns'], 'table columns') : []
      raise Error, 'Publication table must define at least one column.' if columns.empty?

      columns.map { |column| PublicationText.single_line(column, 'table column') }
    end

    def table_row(row, width)
      cells = PublicationText.list(row, 'table row')
      raise Error, "Publication table row has #{cells.size} cells; #{width} columns are defined." if cells.size != width

      table_line(cells.map { |cell| PublicationText.single_line(cell.to_s, 'table cell') })
    end

    def table_line(cells) = "| #{cells.map { |cell| PublicationText.table_cell(cell) }.join(' | ')} |"

    def details
      items = PublicationText.list(@content['details'], 'details').tap { validate_details(it) if @description }
      items.map { details_block(it) }
    end

    def validate_details(items)
      [UsageDetails, PublicationSettings, SkillsUsed, TimingsDetails, WipDetails].each { it.refuse_free_form!(items) }
      refuse_supplied_history(items)
    end

    # Only the helper writes the history, from the previous body.
    def refuse_supplied_history(items)
      summary = ProvenanceHistory::SUMMARY
      return unless items.any? { |item| item.is_a?(Hash) && item['summary'].to_s.strip.casecmp?(summary) }

      raise Error, 'Publication provenance history is carried from the PR body, not supplied as a details item.'
    end

    def details_block(detail)
      summary = PublicationText.summary_text(detail['summary'], 'details summary')
      body = PublicationText.required(detail['body'], "details #{summary}")
      "<details>\n<summary>#{summary}</summary>\n\n#{body}\n\n</details>"
    end
  end
end
