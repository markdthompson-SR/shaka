# frozen_string_literal: true

require 'yaml'
require_relative '../error'
require_relative '../repository_config/review_schema'
require_relative '../repository_config/reviewer_entry'
require_relative '../reviewer_launch_settings'
require_relative '../review_coverage'
require_relative '../reviewer_selection'
require_relative '../review_attestation'
require_relative '../local_review/opencode'
require_relative 'paths'
require_relative 'checkout_path'

module Shaka
  module Configuration
    # The reviewers one machine can run, from ~/.agents/shaka/local-reviewers.yml. An entry that
    # matches a repository entry fills a model or effort the repository leaves unset. Any other entry
    # is a fallback, which selection uses only when the repository's reviewers cannot fill the round.
    # Doctor and the review runner both match entries through #match.
    class MachineReviewers
      KEYS = %w[cli provider model_family model effort].freeze
      FILLS = %w[model effort].freeze
      Entry = RepositoryConfig::ReviewerEntry

      # The home directory the list lives in: the HOME variable, read the same way everywhere, so
      # selection, doctor, the probe, and the run agree even when HOME is unset.
      def self.home(environment = ENV) = environment['HOME']

      # This machine's list, refused when it lies inside `root`, the checkout under review.
      def self.for_checkout(root) = load(home:, root:)

      # Nil when the file is absent or no home directory is known. An entry can choose a reviewer, so
      # a file that resolves inside `root`, the checkout under review, is refused: a branch must not
      # supply that choice.
      def self.load(home:, root: nil)
        return if home.nil? || home.empty?

        path = File.join(home, Paths::MACHINE_REVIEWERS)
        return unless File.exist?(path)

        # Only a real checkout can supply the file; doctor may run from a home directory.
        CheckoutPath.refuse_inside!(path, root) if root && File.exist?(File.join(root, '.git'))
        new(path, read(path).each_with_index.map { |entry, index| entry!(entry, "#{path} reviewers[#{index}]") })
      end

      def self.read(path)
        data = YAML.safe_load_file(path)
        raise Error, "#{path} must set version: 1" unless data.is_a?(Hash) && data['version'] == 1
        raise Error, "#{path} reviewers must be a list" unless data['reviewers'].is_a?(Array)

        data['reviewers']
      rescue Psych::Exception => e
        raise Error, "#{path} is not valid YAML: #{e.message.lines.first.strip}"
      rescue SystemCallError => e
        raise Error, "#{path} is unreadable: #{e.message}"
      end

      # An entry names its reviewer by `cli` or by `provider` and `model_family`, as the
      # repository's entries do, and reads back as that pair.
      def self.entry!(entry, label)
        raise Error, "#{label} must be a mapping" unless entry.is_a?(Hash)

        unknown = entry.keys - KEYS
        raise Error, "#{label} has unknown key #{unknown.first}" unless unknown.empty?

        settings!(entry, label)
        Entry.new(entry, label).to_h
      end

      # The same checks the repository's reviewer entries get.
      def self.settings!(entry, label)
        schema = RepositoryConfig::ReviewSchema
        schema.model_name!(entry['model'], "#{label} model") if entry.key?('model')
        schema.effort_level!(entry['effort'], "#{label} effort") if entry.key?('effort')
      end

      attr_reader :path

      # The providers a repository's `provider_coverage` names, which fallbacks must belong to. A
      # review-only reader skips the schema, so a malformed value cannot stop a run that needs none.
      def self.covered(review)
        setting = ReviewCoverage.setting(review.is_a?(Hash) ? review : {}, ReviewCoverage::KEY)
        ReviewCoverage.names(Array(setting).grep(String))
      end

      # Several entries may share a CLI with different models; the same CLI and model twice is
      # a mistake, since only the first could ever match.
      def initialize(path, entries)
        @path = path
        @entries = entries
        keys = entries.map { |entry| key(entry) }
        raise Error, "#{path} lists a reviewer more than once" unless keys.uniq.size == keys.size
      end

      def labels = @entries.map { |entry| label(entry) }

      # The first entry for the same CLI whose model does not conflict: either side leaves
      # `model` unset, or both name the same model, compared without case.
      def match(repository_entry)
        return unless repository_entry.is_a?(Hash)

        @entries.find { |entry| matches?(entry, repository_entry) }
      end

      # The machine values a repository entry leaves unset; the repository's own values win, and a
      # reviewer the repository does not list gets none.
      def fill(repository_entry)
        match(repository_entry)&.slice(*FILLS)&.reject { |key, _| repository_entry.key?(key) } || {}
      end

      # The entries that are fallbacks in this repository: see #fallback_review.
      def fallbacks(repository_entries, covered: [])
        fallback_review(repository_entries, covered:).filter_map { |entry, reason| entry unless reason }
      end

      # Each entry no repository entry matches, with why it is not a fallback here, or nil when it is
      # one. A reviewer is its CLI and model, so an entry for a listed CLI with a model no repository
      # entry names is its own reviewer. A fallback must belong to a covered provider when coverage is
      # set, and must pass the checks its run makes before launch.
      def fallback_review(repository_entries, covered: [])
        agents = Array(repository_entries).grep(Hash)
        @entries.reject { |entry| agents.any? { |other| matches?(entry, other) } }
                .map { |entry| [entry, ineligible(entry, covered)] }
      end

      # The model and effort this machine supplies when `reviewer` reviews: what a matching entry
      # fills in for the repository entry that names it, or a fallback's own values. `model` is the
      # model the run uses when the task names one. A fresh host report ran no CLI, so
      # `fallback: false` leaves a fallback's values out.
      def values_for(repository_entries, reviewer, model: nil, covered: [], fallback: true)
        entry = ReviewAttestation.entry(repository_entries, reviewer)
        return fill(model ? entry.merge('model' => model) : entry) if entry
        return {} unless fallback

        found = fallbacks(repository_entries, covered:).find do |other|
          ReviewAttestation.same?(ReviewAttestation.reviewer(other), reviewer)
        end
        found ? found.slice(*FILLS) : {}
      end

      def label(entry)
        pair = entry.values_at('provider', 'model_family').map(&:downcase)
        cli = Entry.cli(*pair) || pair.join('/')
        entry['model'] ? "#{cli} (model #{entry['model']})" : cli
      end

      private

      def ineligible(entry, covered)
        return 'Shaka has no adapter for its CLI' unless adapter?(identity(entry))
        return 'its model is not a valid reviewer name' if entry['model'] && !valid_name?(entry['model'])

        provider = entry['provider'].downcase
        return "provider_coverage does not name #{provider}" unless covered.empty? || covered.include?(provider)

        ReviewerLaunchSettings.refusal(identity(entry), model: entry['model'], effort: entry['effort'])
      end

      def adapter?(id) = ReviewerSelection::SUPPORTED_REVIEWERS.include?(id) || LocalReviewOpencode.reviewer?(id)

      # A fallback's model becomes part of a `--reviewer` value, which only these names can spell.
      def valid_name?(model) = model.match?(ReviewAttestation::ReviewerNames::MODEL)

      def identity(entry) = entry.values_at('provider', 'model_family').join('/').downcase

      def matches?(entry, repository_entry)
        identity(entry) == identity(repository_entry) && compatible?(entry['model'], repository_entry['model'])
      end

      def compatible?(model, other) = model.nil? || other.nil? || model.downcase == other.to_s.downcase

      def key(entry) = [identity(entry), entry['model']&.downcase]
    end
  end
end
