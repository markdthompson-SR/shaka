# frozen_string_literal: true

require 'cgi'
require 'digest'
require_relative '../error'
require_relative '../repository_config/validation'
require_relative '../publication/publication'

require_relative '../reviewer_settings'
require_relative 'evidence'
require_relative 'fallback'
require_relative 'finding'
require_relative 'summary'
require_relative 'bound'
require_relative 'budget'
require_relative 'triage'
require_relative 'settings_rereview'
require_relative 'assessment_view'
require_relative 'bundle'
require_relative 'usage'

module Shaka
  # Renders one pull request comment for a local adversarial review: a summary a reader skims,
  # each report and what became of its findings collapsed beneath it, and the last round's
  # attestation as the closing line, which is where `merge` reads review evidence.
  class LocalReviewComment
    KEY = 'local-adversarial-review'
    TITLE = '# Local Adversarial Review'
    COLUMNS = %w[Round Commit Reviewer Findings Tokens Cost].freeze
    LOCAL_PATH = LocalReviewFallback::LOCAL_PATH
    def self.render(content) = new(content).render

    # With the pull request's `repository`, each commit links to GitHub; `published` answers whether
    # GitHub has a commit, so one lost to a rebase is named without a broken link.
    def initialize(content, repository: nil, published: nil, rebased: nil)
      raise Error, 'Local review content must be an object.' unless content.is_a?(Hash)

      LocalReviewBundle.version!(content)
      raise Error, 'Expected a GitHub repository in OWNER/REPO form.' unless
        repository.nil? || repository.match?(%r{\A[\w-]+/[\w.-]+\z})

      @links = LocalReviewLinks.new(repository, published, rebased)
      @rounds = build_rounds(PublicationText.list(content['rounds'], 'rounds'))
      @fallback = content['fallback']
      @task_budget = LocalReviewBudget.record_from(content, completed: @rounds.size)
      @bound = LocalReviewBound.for_report(@rounds, content, budget: @task_budget)
      @assessment_view = LocalReviewAssessmentView.new(content, links: @links)
    end

    def loop_summary = @assessment_view.summary(@rounds, @links, LocalReviewSummary.new(@rounds).lines.first)

    def render
      blocks = [TITLE, table, *LocalReviewSummary.new(@rounds).lines, *fallback_notice, *settings_notice,
                *LocalReviewBudget.notice(@task_budget, completed: @rounds.size),
                *@bound.lines,
                *LocalReviewTriage.section(@rounds, @links),
                *round_details,
                @rounds.last.attestation]
      "#{blocks.join("\n\n")}\n"
    end

    # Reports are published verbatim, so a stray fence or disclosure tag in one can swallow the rest
    # of the comment. GitHub's own rendering decides that; a regex over Markdown cannot.
    def check_rendering!(html)
      closing = %r{<p\b[^>]*>#{Regexp.escape(CGI.escapeHTML(@rounds.last.attestation))}</p>\s*\z}
      disclosures = [html.scan(/<details\b/).size, html.scan('</details>').size]
      return if html.match?(closing) && disclosures == [disclosure_count] * 2 && summaries_in_order?(html)

      raise Error, 'A review report leaves its markup open or adds disclosure tags, so GitHub would not show ' \
                   'each round collapsed with the attestation last. Fix the report and publish again.'
    end

    private

    # A fix is evidence only once a later round has reviewed a new head. Without git, only these
    # structural checks apply; `review run --ledger` checks the history itself.
    def build_rounds(specs)
      raise Error, 'Local review content needs at least one round.' if specs.empty?

      rounds = specs.each_with_index.map { |round, index| Round.new(round, index + 1) }
      check_order!(rounds)
      LocalReviewSettingsRereview.mark!(rounds)
    end

    def check_order!(rounds)
      LocalReviewSettingsRereview.check!(rounds)
      LocalReviewTriage.check!(rounds)
      fixer = rounds.select { |round| round.head == rounds.last.head }.find { |round| round.findings.any?(&:fixed?) }
      raise Error, "Round #{fixer.number} records fixes no later round reviewed; review the fix head first." if fixer

      rounds.each(&:check_fixes_follow!)
    end

    # A fence opened in one report and closed in the next hides the boundary between them, including
    # the next round's own summary; balanced tags the reports supply cannot stand in for it.
    def disclosure_count = @rounds.size

    def summaries_in_order?(html)
      offset = 0
      @rounds.all? do |round|
        found = html.index("<summary>#{round.summary}</summary>", offset)
        offset = found + 1 if found
      end
    end

    # A finding whose id was marked fixed on an earlier commit and comes back is flagged where it
    # returns. Reviewers of one commit all read it before any of its fixes, so none of them is flagged.
    def round_details
      @rounds.chunk(&:batch).flat_map { |_, batch| LocalReviewTriage.details(batch) }
    end

    # Every round usually shares one prompt, so it is named once below the table rather than per row.
    def table
      rows = [line(COLUMNS), line(['---'] * COLUMNS.size), *@rounds.map { |round| line(round.cells(@links)) }]
      "#{rows.join("\n")}\n\n#{LocalReviewSummary.prompts(@rounds, @links)}"
    end

    # Escaping backslashes first keeps a supplied `\|` from ending its cell early.
    def line(cells) = "| #{cells.map { |cell| cell.gsub(/[\\|]/) { |char| "\\#{char}" } }.join(' | ')} |"

    def settings_notice
      text = @rounds.flat_map(&:setting_summaries).join(' ')
      return [] if text.empty?

      ["**Reviewer settings:** #{text}"]
    end

    def fallback_notice = LocalReviewFallback.notice(@fallback)

    # One reviewed commit, its reviewer settings, and the report whose attestation it carries.
    class Round
      include LocalReviewSettingsRereview

      attr_reader :head, :reviewer, :findings, :number

      def initialize(spec, number)
        raise Error, "Local review round #{number} must be an object." unless spec.is_a?(Hash)

        @spec = spec
        @number = number
        @head = spec['head'].to_s
        raise Error, "Round #{number} head must be a full commit SHA." unless @head.match?(LocalReviewEvidence::SHA)

        # Read as `merge` reads a closing line, so a comment merge would ignore is never published.
        @reviewer = ReviewAttestation.stored(@spec['reviewer']) or
          raise Error, "Round #{number} reviewer must name a reviewer as #{ReviewAttestation::VALUE} or its fields."
        @report = read_report
        @findings = LocalReviewFinding.list(spec['findings'], "round #{number} finding")
        check_count!
      end

      # The reviewer cell leads with the identity the attestation names; `review reply` reads it back.
      # Line breaks keep each setting whole when GitHub narrows the column.
      def cells(links)
        effort, = ReviewAttestation.closing(@report)
        [@number.to_s, links.commit(@head), "#{@reviewer}<br>model #{optional('model')}<br>effort #{effort}",
         finding_count, usage_record ? LocalReviewUsage.tokens(usage_record) : optional('tokens'), cost]
      end

      # The attested count, then what became of those findings, such as `2 (1 fixed, 1 documented)`.
      def finding_count = ReviewAttestation.closing(@report)[1] + outcome

      def usage_record = @spec['usage_record']

      def commands = @spec['commands']

      def review_policy = @spec['review_policy']

      # A supplied single-line value, or nil when the round leaves it out.
      def value(name) = (field(name) unless @spec[name].nil? || @spec[name].to_s.strip.empty?)

      def summary
        effort, findings = ReviewAttestation.closing(@report)
        noun = findings == '1' ? 'finding' : 'findings'
        PublicationText.summary_text("Round #{@number} · #{@head[0, 7]} · #{@reviewer}#{label} · " \
                                     "effort #{effort} · #{findings} #{noun}", 'round summary')
      end

      # A reviewer of a commit that several reviewed shows how its findings were collated; the
      # generated findings view gives each finding's outcome once.
      def details(collated: false)
        after = collated ? LocalReviewTriage.collated_as(self) : ''
        "<details>\n<summary>#{summary}</summary>\n\n#{selection_hint}#{@report.strip}\n\n#{after}</details>"
      end

      # Keep arbitrary hint text literal, even when it contains Markdown or disclosure tags.
      def selection_hint
        return unless @spec.key?('selection_hint')

        hint = RepositoryConfig::Validation.reviewer_hint!(@spec['selection_hint'], 'selection_hint')
        literal = hint.gsub(/[[:punct:]]/) { |char| "&##{char.ord};" }
        "Selection hint: <code>#{literal}</code>\n\n"
      end

      def attestation = ReviewAttestation.read(@report).line

      # The report as every Shaka comment publishes it, verbatim inside its disclosure.
      def published_report = @report.strip

      # Identifies the ledger this round opened: its report never changes once written.
      def report_digest = Digest::SHA256.hexdigest(@report)

      def prompt(links)
        source = optional('prompt_source', 'Shaka default')
        ref = @spec['criteria_ref']
        return "#{source} · criteria not supplied" if ref.nil?
        raise Error, "Round #{@number} criteria_ref must be a full commit SHA." unless
          ref.to_s.match?(LocalReviewEvidence::SHA)

        "#{source} · criteria #{links.criteria(ref)}"
      end

      def check_fixes_follow!
        return unless @findings.any? { |finding| finding.fixed? && finding.commit == @head }

        raise Error, "Round #{@number} records a fix in the commit it reviewed; commit the fix."
      end

      def setting_summaries
        ReviewerSettings.notices(ReviewAttestation.family(@reviewer), model: notice_model, effort: notice_effort)
                        .map { |notice| notice.fetch('summary') }
      end

      private

      # Every finding the report counts needs its disposition before the comment can go out.
      def check_count!
        counted = ReviewAttestation.closing(@report)[1].to_i
        return if @findings.size == counted

        raise Error, "Round #{@number}'s report counts #{counted} findings; #{@findings.size} were recorded."
      end

      def outcome
        return '' if @findings.empty?

        counts = @findings.group_by(&:disposition).map { |status, items| "#{items.size} #{status.tr('_', ' ')}" }
        " (#{counts.join(', ')})"
      end

      # A subscription session has no per-token bill; its API-equivalent estimate is marked as one.
      def cost
        return LocalReviewUsage.cost(usage_record) if usage_record

        estimate = value('estimate')
        value('cost') || (estimate ? "#{estimate} est." : 'UNKNOWN')
      end

      def field(name) = PublicationText.single_line(@spec[name], "round #{@number} #{name}").strip

      def optional(name, default = 'UNKNOWN')
        value = @spec[name]
        value.nil? || (value.is_a?(String) && value.strip.empty?) ? default : field(name)
      end

      def configured(name)
        value = optional(name)
        value == 'UNKNOWN' ? nil : value
      end

      # `model` is the routed model from native usage, so only an explicit request is a setting.
      def notice_model = configured('requested_model')

      def notice_effort = configured('effort') || attested_effort

      def attested_effort
        effort, = ReviewAttestation.closing(@report)
        effort == 'UNKNOWN' ? nil : effort
      end

      def read_report
        path = field('report')
        text = File.read(path, encoding: 'UTF-8')
        raise Error, "Round #{@number} report is not UTF-8." unless text.valid_encoding?
        unless LocalReviewEvidence.valid?(text, head: @head, reviewer: @reviewer)
          raise Error, "Round #{@number} report does not close with #{ReviewAttestation.opening(@head, @reviewer)}."
        end

        text
      end
    end
  end
end
