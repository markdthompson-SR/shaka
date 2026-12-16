# frozen_string_literal: true

require_relative 'evidence/verification'
require_relative 'evidence/public_settings'
require_relative 'repository_config'
require_relative 'published_results'
require_relative 'publication/feature_guard'
require_relative 'opening_publication'
require_relative 'pr_template'
require_relative 'review_coverage'
require_relative 'ready_time'
require_relative 'local_review/ledger'
require_relative 'configuration'
require_relative 'configuration/personal_privacy'
require_relative 'earlier_review'

module Shaka
  # Consumes existing results; never stores a second receipt or rewrites an earlier one.
  # Reading, verification, and publication policy live outside publication/, whose renderers a
  # rendering preview loads from the PR head. publication/settings.rb renders the block.
  class PublicationSettings
    SUMMARY = 'Shaka settings used'
    MISSING_REF = 'Withheld: settings not read; rerun description with --ref'
    UNAVAILABLE_SETTINGS = 'Withheld: settings unavailable; fix seam check --ref, then rerun description'
    NO_SETTINGS = 'Withheld: this repository has no Shaka settings'

    def self.refuse_free_form!(items)
      return unless items.any? { |item| item.is_a?(Hash) && item['summary'].to_s.strip.casecmp?(SUMMARY) }

      raise Error, 'Shaka settings must come from validation/review results, not a details item.'
    end

    def self.prepare(root:, ref:, pull:, options:, github:)
      FeaturePublication.check(github:, pull:, flow: options.fetch(:publication_flow, 'feature'))
      repository = github.repository
      verdict = verify(root:, ref:, repository:, pull:, options:)
      required = verdict&.key?('checks')
      current, review, config = (current_settings(root:, ref:, repository:, required:) if ref)
      new(verdict:, current:, location_diagnostic: ref ? UNAVAILABLE_SETTINGS : MISSING_REF, repository:,
          reviewer_shortfall: reviewer_shortfall(verdict, review), time_zone: config&.time_zone,
          ignored_human_comments: config&.pr_description&.fetch('ignored_human_comments', nil),
          ready_gate: ReadyTime.gate(config, override: options[:ci_review_wait]), config:,
          privacy: Configuration::PersonalPrivacy.load).with_template(root:, ref:, config:)
    end

    # Current results win. Failing those, a commit whose description already shows verified results
    # keeps them, because nothing a reader relied on has changed; only settings drift falls back.
    def self.verify(root:, ref:, repository:, pull:, options:)
      kept = kept_results(pull, repository, options)
      paths = { validation: options[:validation], review: options[:review] }
      return kept unless paths.values.any?
      raise Error, 'Settings publication requires --ref and --root' unless ref && options[:root]

      verdict = Evidence::Verification.new(root:, ref:, repository:, head: pull.dig('head', 'sha'), paths:).run
      return kept if kept && PublishedResults.settings_drift?(verdict)
      raise Error, 'Settings evidence is missing or stale; rerun affected validation/review' unless
        verdict['status'] == 'ready'

      omitted_reviewers!(verdict)
      verdict
    end

    # A rendering preview loads the head's renderers, and one older than this code cannot render a kept line.
    def self.kept_results(pull, repository, options)
      PublishedResults.read(pull, repository) unless options[:rendering_preview_root]
    end

    # A review run's result names its ledger round. Every reviewer of that round's batch read the same
    # commit under the same settings, so leaving one's result out would publish it as not reviewing.
    def self.omitted_reviewers!(verdict)
      results = Array(verdict.dig('checks', 'review')).map { |entry| entry['original'] }
      omitted = results.flat_map { |result| batch_reviewers(result) }.uniq -
                results.map { |result| ReviewAttestation.canonical(result['reviewer']) }
      return if omitted.empty?

      raise Error, "#{omitted.join(', ')} also reviewed this commit in the review ledger; pass each " \
                   "reviewer's saved result with its own --review-result. For a lost result, run " \
                   '`review check` with that reviewer and its report from the ledger.'
    end

    # Reviewers compare as the ledger compares them, in any recorded form.
    def self.batch_reviewers(result)
      ledger = result['ledger']
      return [] unless ledger.is_a?(String) && File.file?(ledger)

      LocalReviewLedger.new(ledger).batch_reviewers(result['round'], head: result['head'], reviewer: result['reviewer'])
    end

    # Returns the public settings snapshot, the trusted review settings, and the loaded settings. A bad personal
    # time zone must not lose the first two.
    def self.current_settings(root:, ref:, repository:, required: false)
      OpeningPublication.with_safe_path(root:, select_gh: false) do |candidate_root|
        config, _settings, _kind, current = Evidence::Inputs.capture(root: candidate_root, ref:, repository:)
        [current, config.review, config]
      end
    rescue Error, SystemCallError
      raise if required
    end

    # Only a completed or host-reported review reaches a ready verdict, so each bound one counts.
    # A repository that requires no review falls short only when a review was run anyway.
    def self.reviewer_shortfall(verdict, review)
      return unless verdict&.key?('checks') && review

      reviewers = Array(verdict.dig('checks', 'review')).filter_map { |entry| entry.dig('original', 'reviewer') }
      return if reviewers.empty? && verdict['review_required'] == false

      ReviewCoverage.shortfall(review, reviewers)
    end

    def initialize(verdict: nil, current: nil, location_diagnostic: MISSING_REF, repository: nil, # rubocop:disable Metrics/ParameterLists
                   reviewer_shortfall: nil, time_zone: nil, ready_gate: nil, config: nil, ignored_human_comments: nil,
                   privacy: Configuration::PersonalPrivacy.new({}))
      @privacy = privacy
      @config = config
      @ready_gate = ready_gate
      @ignored_human_comments = ignored_human_comments
      @reviewer_shortfall = reviewer_shortfall
      @time_zone = time_zone
      @repository = repository
      @verdict = verdict
      @current = current
      @location_diagnostic = location_diagnostic
    end

    # An unknown policy cannot authorize publishing the checkout path, even on unfinished PRs.
    def include_checkout_path? = @current&.fetch('wip.include_checkout_path', false) == true

    # The repository's choice first, then the user's, which can only hide the path. Unread settings keep the
    # diagnostic, because it names the recovery step; a repository with no settings has no --ref to recover.
    def path_redaction
      return 'REDACTED' if @current&.fetch('wip.include_checkout_path', nil) == false
      return settings_missing? ? NO_SETTINGS : @location_diagnostic unless include_checkout_path?

      Configuration::PersonalPrivacy::REDACTION unless @privacy.checkout_path?
    end

    # True when the repository has no Shaka settings at all, which the description states after its opening
    # lines, above the summary.
    def settings_missing? = @missing == true

    # Asked only when no settings were read, so a missed --ref in a repository with settings keeps the
    # recovery the settings block names.
    def with_missing_settings(root) = tap { @missing = @current.nil? && Configuration.checkout_without_contract?(root) }

    # The user's own choices, read for this publication; nothing hidden when none were read.
    attr_reader :privacy

    # Reads the pull request template's headings for the description; publication/settings.rb exposes them.
    def with_template(root:, ref:, config:)
      tap { @template_headings = PrTemplate.layout(root:, ref:, config:) }
    end

    # Only resolved settings can establish whether the repository opted out.
    def attribution? = @current&.fetch('pr_description.show_shaka_credit', false) == true

    # When the repository publishes a code walkthrough, which decides whether the links line holds its slot.
    def walkthrough_publish = RepositoryConfig::WalkthroughSchema.publish(@config)

    # An unread setting leaves the list on: the agent passed a comment read for it, and leaving
    # the list out would hide what people wrote.
    def human_comments? = @current&.fetch('pr_description.show_human_comments', nil) != false

    def human_comment_rows
      rows = @current&.fetch('pr_description.max_human_comments', nil)
      rows.is_a?(Integer) && rows.positive? ? rows : RepositoryConfig::DEFAULT_PR_DESCRIPTION.fetch('max_human_comments')
    end

    # Unread settings hide nothing, so every comment a person wrote stays listed.
    def ignored_human_comments = @ignored_human_comments.is_a?(Array) ? @ignored_human_comments.grep(String) : []

    # The bound results Verification reports and what gates readiness; nil when not read.
    attr_reader :verdict, :ready_gate

    # The trusted settings read at --ref, so the description rates risk with the areas merge uses; nil without them.
    attr_reader :config
  end
end
