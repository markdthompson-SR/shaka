# frozen_string_literal: true

require_relative '../error'
require_relative '../repository_config/reviewer_entry'

module Shaka
  module ReviewAttestation
    # How a reviewer is named: by a command-line value, a settings entry, or a value a ledger or result
    # recorded. ReviewAttestation extends this, so each reads as ReviewAttestation.parse and so on.
    module ReviewerNames
      Entry = RepositoryConfig::ReviewerEntry
      # How a command-line value names a reviewer.
      VALUE = 'CLI[/MODEL]'
      # A model in a reviewer's name: letters and digits joined by separators, with an optional bracketed suffix
      # such as Claude Code's `[1m]`, so it reads the same in a value and renders literally in Markdown, where
      # `www.` and `://` would become links.
      MODEL = %r{\A(?!(?i:.*(?:www\.|://)))[A-Za-z0-9]+(?:(?:_|[.:/+-]+)[A-Za-z0-9]+)*(?:\[[A-Za-z0-9]+\])?\z}

      # One reviewer: the CLI that runs it and the model its settings name, if any. The provider is the
      # company the CLI's model comes from. Effort is never part of who reviewed.
      Reviewer = Data.define(:cli, :model, :provider) do
        def initialize(cli:, provider:, model: nil) = super

        # The command-line spelling, such as `claude/claude-sonnet-5-5` or `codex`.
        def to_s = model ? "#{cli}/#{model}" : cli

        def to_h = { 'cli' => cli, 'model' => model, 'provider' => provider }.compact
      end

      # The reviewer a review.local_review_agents entry, already normalized to its provider and model family, names.
      def reviewer(entry)
        provider, family = entry.values_at('provider', 'model_family')
        Reviewer.new(cli: cli_for(provider, family), model: entry['model'], provider:)
      end

      # The review.local_review_agents entry that names reviewer. An entry without a model names only a reviewer
      # without one, so `claude` never takes the settings of `claude/claude-sonnet-5-5`.
      def entry(entries, reviewer)
        Array(entries).grep(Hash).find { named_entry?(it) && same?(self.reviewer(it), reviewer) }
      end

      # Only an entry whose provider and family a supported CLI runs can be named. A read that skips the schema
      # may meet another entry's malformed model, which must not stop the lookup.
      def named_entry?(entry)
        pair = entry.values_at('provider', 'model_family')
        pair.all?(String) && !Entry.cli(*pair).nil? && [NilClass, String].include?(entry['model'].class)
      end

      # The PROVIDER/FAMILY name tables keyed by a CLI's model family use, such as the reviewer settings catalog.
      def family(reviewer)
        pair = Entry.pair(reviewer.cli.downcase, reviewer.model)
        return pair.join('/') if pair

        (reviewer.cli.include?('/') ? reviewer.cli : "#{reviewer.provider}/#{reviewer.cli}").downcase
      end

      # A command-line value: CLI[/MODEL], split at the first `/`, naming a supported CLI. OpenCode needs a
      # model, whose name gives the company.
      def parse(text)
        cli, model = text.to_s.split('/', 2)
        cli = cli.to_s.downcase
        opencode = Entry.opencode_refusal(model) if cli == Entry::OPENCODE
        raise Error, "OpenCode reviewer #{text} #{opencode}" if opencode

        pair = Entry.pair(cli, model)
        raise Error, refusal(text) unless pair && (model.nil? || model.match?(MODEL))

        Reviewer.new(cli:, model:, provider: pair.first)
      end

      # A reviewer a ledger, evidence result, or rendered round recorded: its fields, the CLI[/MODEL] spelling, or the
      # PROVIDER/FAMILY spelling earlier releases stored, told apart by whether the first part names a provider. Nil
      # when the value names none.
      def stored(value)
        case value
        when Reviewer then value
        when Hash then from_fields(value)
        when String then (named(value) if provider?(value.split('/').first)) || parse_or_named(value)
        end
      end

      # A value no CLI parses may still be an old PROVIDER/FAMILY an earlier release recorded, such as `acme/model`.
      def parse_or_named(value)
        parse(value)
      rescue Error
        named(value)
      end

      def from_fields(value)
        Reviewer.new(**value.slice('cli', 'model', 'provider').transform_keys(&:to_sym)) if
          %w[cli provider].all? { value[it].is_a?(String) }
      end

      def provider?(name) = Entry::CLIS.values.any? { it.first == name.to_s.downcase }

      # An old PROVIDER/FAMILY value gets a pointer to its CLI.
      def refusal(text)
        cli = named(text.to_s)&.cli if provider?(text.to_s.split('/').first)
        return "Reviewer values name the CLI now: use #{cli} or #{cli}/MODEL instead of #{text}" if cli

        "Reviewer value must be #{VALUE}, with CLI one of " \
          "#{Entry.names.join(', ')} and MODEL letters and digits joined by " \
          ". : / + - or a single _, with an optional [suffix]: #{text}"
      end

      # A pair no supported CLI runs keeps its whole spelling, so no CLI[/MODEL] value can name it.
      def cli_for(provider, family)
        Entry.cli(provider, family) || "#{provider}/#{family}"
      end

      private :from_fields, :provider?, :refusal, :cli_for, :named_entry?, :parse_or_named
    end
  end
end
