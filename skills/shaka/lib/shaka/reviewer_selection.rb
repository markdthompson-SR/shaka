# frozen_string_literal: true

require_relative 'error'
require_relative 'review_attestation'

module Shaka
  # Chooses which local reviewers to run on one head.
  #
  # What makes a review adversarial is the context, not the model: a fresh session that did not
  # produce the change reviews it honestly, even when it runs the model that wrote it. So there is
  # no disqualifying identity here and no blocker. A different provider is preferred because
  # different providers notice different things, and the implementation model in a fresh context is
  # an ordinary answer when no other is available. When a round runs several reviewers, the first
  # still prefers a different provider and the rest follow the supplied preference order.
  class ReviewerSelection
    IDENTITY = %w[provider model_family].freeze
    SUPPORTED_REVIEWERS = %w[openai/codex anthropic/claude xai/grok deepseek/openrouter google/gemini].freeze
    AVAILABLE = 'available'
    UNAVAILABLE = 'unavailable'
    NOT_SET_UP = 'not set up on this machine'
    SAME_PROVIDER = 'same provider as the implementation'
    NOTES = {
      'different_provider' => 'Run %s: a provider that did not implement this.',
      'same_provider' => 'Run %s: no other provider is available, and its context is still fresh.',
      'same_model' => 'No listed reviewer is available. Run %s in a fresh context, which is a ' \
                      'valid review, and the GitHub reviews still run on the pushed branch.'
    }.freeze

    def self.parse(text)
      provider, family, extra = text.to_s.split('/', -1)
      parts = [provider, family]
      valid = extra.nil? && parts.all? do |part|
        part.is_a?(String) && part.strip.match?(/\A[^[:space:]]+(?: [^[:space:]]+)*\z/)
      end
      raise Error, "Reviewer identity must be PROVIDER/MODEL_FAMILY: #{text}" unless valid

      { 'provider' => provider.strip, 'model_family' => family.strip }
    end

    # Reviewers are repository entries; implementers and unavailable are ReviewAttestation::Reviewer values.
    # not_set_up lists the PROVIDER/FAMILY of each CLI this machine lacks, or lacks an API key for; its
    # reviewers are skipped like unavailable ones but reported under their own reason so the gap stays visible.
    def initialize(reviewers:, implementers:, unavailable: [], not_set_up: [], count: 1)
      @hints = Array(reviewers).to_h { |entry| [ReviewAttestation.reviewer(entry), entry['hint']] }
      @implementers = implementers
      @unavailable = unavailable
      @not_set_up = not_set_up
      @count = count
    end

    def call(coverage: false, preferred: [])
      raise Error, 'At least one implementer identity is required.' if @implementers.empty?
      raise Error, 'The reviewer count must be at least 1.' unless @count.is_a?(Integer) && @count.positive?

      # Rank the run, but keep coverage diagnostics in configuration order.
      ranked = (preferred & @hints.keys) | @hints.keys
      reasons = ranked.map { |entry| [entry, reason(entry)] }
      selected = pick(reasons)
      verdict(selected, reasons, coverage)
    end

    private

    # Prefer a provider that did not implement the change; otherwise any available entry will do.
    def pick(reasons)
      [AVAILABLE, SAME_PROVIDER].each do |wanted|
        found = reasons.find { |_, why| why == wanted }
        return found.first if found
      end
      nil
    end

    def reason(entry)
      return UNAVAILABLE if unavailable?(entry)
      return NOT_SET_UP if @not_set_up.any? { |family| family.casecmp?(ReviewAttestation.family(entry)) }
      return SAME_PROVIDER if providers.include?(fold(entry.provider))

      AVAILABLE
    end

    def verdict(selected, reasons, coverage)
      outcome = outcome_for(selected, reasons)
      order = run_order(selected, reasons, coverage)
      {
        'outcome' => outcome,
        'reviewer' => reviewer_for(outcome, selected),
        'reviewers' => order,
        'implementation_providers' => providers,
        'considered' => considered(reasons.to_h),
        'note' => note(outcome, order)
      }
    end

    def considered(reasons)
      @hints.map do |entry, hint|
        { 'reviewer' => identity(entry), 'reason' => reasons.fetch(entry), 'hint' => hint }.compact
      end
    end

    def outcome_for(selected, reasons)
      return reasons.assoc(selected).last == AVAILABLE ? 'different_provider' : 'same_provider' if selected

      # A failed implementation-model CLI does not rule out a fresh host context.
      'same_model'
    end

    # The preferred reviewer first, then other available entries in list order up to the count.
    def run_order(selected, reasons, coverage)
      return [implementer] unless selected

      available = reasons.filter_map { |entry, why| entry if [AVAILABLE, SAME_PROVIDER].include?(why) }
      order = [selected, *(available - [selected])]
      order = order.uniq { |entry| fold(entry.provider) } if coverage
      order.first(@count).map(&:to_s)
    end

    def reviewer_for(outcome, selected)
      return identity(selected) if selected
      return implementer if outcome == 'same_model'

      nil
    end

    # Prefer an implementer with a working CLI; any implementer can still review in a fresh host context.
    def available_implementer = @implementers.find { |entry| !unavailable?(entry) }

    # A note naming only the first reviewer reads as the whole round, so it names the rest too.
    def note(outcome, order)
      template = NOTES.fetch(outcome)
      text = template.include?('%s') ? format(template, order.first) : template
      rest = order.drop(1)
      return text if rest.empty?

      "#{text} Also run #{rest.join(', ')} on the same commit: this round needs #{order.size} reviews."
    end

    # One model of a CLI being unavailable leaves its other models available.
    def unavailable?(entry) = @unavailable.any? { |blocked| ReviewAttestation.same?(blocked, entry) }

    def fold(value) = value.to_s.downcase

    def providers = @providers ||= @implementers.map { |entry| fold(entry.provider) }.uniq

    def implementer = identity(available_implementer || @implementers.first)

    def identity(entry) = entry.to_s
  end
end
