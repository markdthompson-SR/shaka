# frozen_string_literal: true

require_relative 'value_token'

module Shaka
  # OpenAI API-equivalent and Codex credit rates, including the API context threshold.
  module OpenAICost
    private

    # Codex names the provider its configuration routes to; a gateway serving a rate-carded
    # OpenAI model is estimated at that model's API list rates, and earns no Codex credits.
    def custom_provider?(provider, model)
      @custom_providers && !%w[openai UNKNOWN].include?(provider) && !UsageValue.token(provider).nil? &&
        @rate_card.openai_model?(model)
    end

    # A reader that names its own providers never bills at Cursor's rates.
    def listed_provider?(provider) = (@custom_providers ? %w[openai] : %w[openai cursor]).include?(provider)

    def custom_price(model, mode, tokens)
      return [nil, 'Codex credits unpriced for a custom provider'] if mode == :credits

      openai_price(model, mode, tokens)
    end

    def openai_price(model, mode, tokens)
      rate = @rate_card.openai_rate(model, mode)
      return [nil, 'Unsupported provider or configured model'] unless rate
      return [nil, 'Codex credits unpriced for reported cache writes'] if mode == :credits && tokens[2].positive?

      [bill(tokens, rate, mode) / 1_000_000, nil]
    end

    def bill(tokens, rate, mode)
      large = mode == :api && tokens[0] > @rate_card.openai_threshold
      @threshold = true if large
      (input_bill(tokens, rate, mode) * (large ? 2 : 1)) +
        (tokens[3] * Rational(rate[2]) * (large ? Rational(3, 2) : 1))
    end

    def input_bill(tokens, rate, mode)
      input, cached, writes = tokens
      input_rate, cached_rate = rate.first(2).map { |value| Rational(value) }
      amount = ((input - cached - writes) * input_rate) + (cached * cached_rate)
      mode == :api ? amount + (writes * input_rate * Rational(5, 4)) : amount
    end
  end
end
