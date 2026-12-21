# frozen_string_literal: true

require_relative '../error'
require_relative 'validation'

module Shaka
  class RepositoryConfig
    # One review.local_review_agents entry, read once. An entry may name its reviewer by `cli`,
    # which fixes the company or, for OpenCode, reads it from the model, or by the original
    # `provider` and `model_family` pair. Every reader gets the same pair back from #to_h, so both
    # spellings select and launch alike.
    class ReviewerEntry
      include Validation

      # Each supported CLI with the provider and model family it runs.
      CLIS = { 'claude' => %w[anthropic claude], 'codex' => %w[openai codex], 'grok' => %w[xai grok],
               'agy' => %w[google gemini], 'openrouter' => %w[deepseek openrouter] }.freeze
      # OpenCode runs models from several companies, so its entries name a ROUTE/MODEL and the provider
      # comes from the model name after the last `/`: `github-copilot/claude-opus-5-5` is Anthropic's,
      # and unrecognized model prefixes fall back to `opencode`.
      OPENCODE = 'opencode'
      COMPANIES = { 'claude' => 'anthropic', 'gpt' => 'openai', 'gemini' => 'google', 'grok' => 'xai',
                    'deepseek' => 'deepseek', 'muse' => 'meta' }.freeze
      HINT = 'hint'
      CLI = 'cli'
      PROVIDER = 'provider'
      MODEL_FAMILY = 'model_family'

      attr_reader :provider, :model_family

      # The review-only reader skips the schema, and earlier releases passed every entry through it
      # unchecked, so an invalid entry cannot stop a review or checkpoint that never uses it. An
      # entry this cannot resolve loses its provider and model family, so it matches no reviewer and
      # lends none its model, effort, or prompt; `seam check` reports it.
      def self.normalize(review)
        agents = review['local_review_agents'] if review.is_a?(Hash)
        return review unless agents.is_a?(Array)

        review.merge('local_review_agents' => agents.map { |entry| resolved(entry) })
      end

      # An OpenCode entry in the earlier spelling is checked too, since its provider must match its model.
      def self.resolved(entry)
        return entry unless entry.is_a?(Hash) && (entry.key?(CLI) || entry[MODEL_FAMILY].to_s.casecmp?(OPENCODE))

        new(entry, 'review.local_review_agents entry').to_h
      rescue Error
        entry.except(PROVIDER, MODEL_FAMILY)
      end
      private_class_method :resolved

      # Every CLI a reviewer entry or value may name.
      def self.names = [*CLIS.keys, OPENCODE]

      # The [provider, model family] a CLI runs with this model, or nil when the CLI is unknown or
      # an OpenCode model is not a valid ROUTE/MODEL.
      def self.pair(cli, model = nil)
        return CLIS[cli] unless cli == OPENCODE

        company = company(model)
        [company, OPENCODE] if company
      end

      # The CLI that runs a [provider, model family] pair, compared without case.
      def self.cli(provider, family)
        pair = [provider.to_s.downcase, family.to_s.downcase]
        return OPENCODE if pair.last == OPENCODE

        CLIS.key(pair)
      end

      def self.company(model)
        return if opencode_refusal(model)

        name = model.split('/').last.downcase
        COMPANIES.find { |prefix, _| name.start_with?("#{prefix}-") }&.last || OPENCODE
      end

      # Why an OpenCode model cannot name a reviewer, or nil when it can.
      def self.opencode_refusal(model)
        return 'needs a model, written ROUTE/MODEL such as anthropic/claude-opus-5-5' unless model.is_a?(String)
        return "model #{model} must not contain '#'; set effort instead" if model.include?('#')
        return if routed_model?(model)

        "model #{model} must be ROUTE/MODEL, such as anthropic/claude-opus-5-5"
      end

      def self.routed_model?(model) = model.split('/', -1).then { it.size >= 2 && it.none? { |s| s.strip.empty? } }
      private_class_method :routed_model?

      def self.validated(entry, label)
        Validation.reviewer_hint!(entry[HINT], "#{label}.#{HINT}") if entry.key?(HINT)
        new(entry, label).to_h
      end

      def initialize(entry, label)
        @entry = entry
        @label = label
        @provider, @model_family = entry.key?(CLI) ? from_cli : written_pair
        opencode! if @model_family.casecmp?(OPENCODE)
      end

      def identity = "#{provider}/#{model_family}"

      def to_h
        { PROVIDER => provider, MODEL_FAMILY => model_family }.merge(@entry.except(CLI, PROVIDER, MODEL_FAMILY))
      end

      private

      # Without `cli` the entry reads exactly as earlier 1.x releases read it.
      def written_pair
        [PROVIDER, MODEL_FAMILY].map do |key|
          raise Error, "missing #{@label} key: #{key}" unless @entry.key?(key)

          component!(@entry[key], key)
        end
      end

      # The provider comes from the model name (or `opencode` for unrecognized prefixes), so a written
      # provider must agree with it.
      def opencode!
        refusal = self.class.opencode_refusal(@entry['model'])
        raise Error, "#{@label}: OpenCode #{refusal}" if refusal
        return if @provider.casecmp?(company = self.class.company(@entry['model']))

        why = company == OPENCODE ? "uses fallback provider #{OPENCODE}" : "is #{company}'s"
        raise Error, "#{@label}.#{PROVIDER} #{@provider} disagrees with model #{@entry['model']}, which #{why}"
      end

      def from_cli
        cli = @entry[CLI]
        return from_opencode if cli == OPENCODE

        pair = CLIS[cli]
        raise Error, "#{@label}.#{CLI} must be one of #{self.class.names.join(', ')}" unless pair

        [PROVIDER, MODEL_FAMILY].zip(pair).map { |key, value| agree!(key, value, cli) }
      end

      # A written provider is kept so opencode! can refuse one the model disagrees with.
      def from_opencode
        agree!(MODEL_FAMILY, OPENCODE, OPENCODE)
        written = component!(@entry[PROVIDER], PROVIDER) if @entry.key?(PROVIDER)
        [written || self.class.company(@entry['model']).to_s, OPENCODE]
      end

      # Case folds as selection folds it, and the spelling the maintainer wrote is kept.
      def agree!(key, value, cli)
        return value unless @entry.key?(key)

        written = component!(@entry[key], key)
        return written if written.downcase == value

        raise Error, "#{@label}.#{key} #{written} disagrees with #{CLI} #{cli}, which runs #{value}"
      end

      # `shaka reviewer` reads identities as PROVIDER/MODEL_FAMILY and strips each part, so a
      # padded or slash-bearing value here would not match the identity the agent passes and a
      # contributing family could pass as eligible.
      def component!(value, key)
        label = "#{@label}.#{key}"
        string!(value, label)
        raise Error, "#{label} must not contain '/'" if value.include?('/')
        raise Error, "#{label} must not start or end with whitespace" if value != value.strip

        value
      end
    end
  end
end
