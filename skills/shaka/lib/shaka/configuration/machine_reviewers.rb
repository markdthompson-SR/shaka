# frozen_string_literal: true

require 'yaml'
require_relative '../error'
require_relative '../repository_config/review_schema'
require_relative '../repository_config/reviewer_entry'
require_relative 'paths'

module Shaka
  module Configuration
    # The reviewers one machine expects to run, from ~/.agents/shaka/local-reviewers.yml. It
    # narrows setup notices and fills a model or effort the repository leaves unset; it never adds
    # a reviewer. Doctor and the review runner both match entries through #match.
    class MachineReviewers
      KEYS = %w[cli provider model_family model effort].freeze
      FILLS = %w[model effort].freeze
      Entry = RepositoryConfig::ReviewerEntry

      # Nil when the file is absent or no home directory is known.
      def self.load(home:)
        return if home.nil? || home.empty?

        path = File.join(home, Paths::MACHINE_REVIEWERS)
        return unless File.exist?(path)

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

      # Labels of the entries no repository entry matches. An entry an earlier one outranks for
      # this repository still matches, and another repository may use it.
      def unused(repository_entries)
        @entries.reject { |entry| Array(repository_entries).any? { |other| matches?(entry, other) } }
                .map { |entry| label(entry) }
      end

      private

      def identity(entry) = entry.values_at('provider', 'model_family').join('/').downcase

      def matches?(entry, repository_entry)
        identity(entry) == identity(repository_entry) && compatible?(entry['model'], repository_entry['model'])
      end

      def compatible?(model, other) = model.nil? || other.nil? || model.downcase == other.to_s.downcase

      def key(entry) = [identity(entry), entry['model']&.downcase]

      def label(entry)
        pair = entry.values_at('provider', 'model_family').map(&:downcase)
        cli = Entry.cli(*pair) || pair.join('/')
        entry['model'] ? "#{cli} (model #{entry['model']})" : cli
      end
    end
  end
end
