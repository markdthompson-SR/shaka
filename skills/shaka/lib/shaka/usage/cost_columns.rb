# frozen_string_literal: true

module Shaka
  # One cost column per configuration and billing mode.
  module CostColumns
    # Hosts whose recorded cost is named in the report; any other recorded cost is Pi's.
    NAMED_NATIVE_SOURCES = %w[openrouter claude-code].freeze

    private

    def column(key, group, reasons)
      configuration, billing = key
      provider, model, routed, effort = configuration
      { provider: provider, model: billed_model(provider, billing, model),
        routed: billed_routed(provider, billing, routed), effort: effort,
        billing: billing, native: native_cost?(group), native_sources: native_sources(group),
        recorded_native: native_recorded?(group), custom: custom_provider?(provider, model) }
        .merge(priced_totals(group, reasons, provider, model))
    end

    def priced_totals(group, reasons, provider, model)
      credits, credit_reason, credits_partial = total(group, :credits)
      api, api_reason, api_partial = total(group, :api)
      reasons << credit_reason if credit_reason && keep_credit_reason?(provider, model, credits, group)
      reasons << api_reason if api_reason
      { credits: credits, api: api, credits_partial: credits_partial, api_partial: api_partial }
    end

    def billed_model(provider, billing, model)
      provider == 'cursor' && billing == 'fast' && model.is_a?(String) ? "#{model}-fast" : model
    end

    # Anthropic names no configured model, so its fast column is distinguished on the routed one.
    def billed_routed(provider, billing, routed)
      provider == 'anthropic' && billing == 'fast' && routed.is_a?(String) ? "#{routed}-fast" : routed
    end

    # Any priced native cost needs the note, including one beside unpriced responses.
    def native_cost?(group)
      group.any? do |record|
        value = record['usage'].is_a?(Hash) ? record['usage']['native_cost_usd'] : nil
        value.is_a?(Numeric) && value.finite? && value >= 0
      end
    end

    def native_recorded?(group)
      group.any? { |record| record['usage'].is_a?(Hash) && record['usage'].key?('native_cost_usd') }
    end

    def native_sources(group)
      group.filter_map do |record|
        usage = record['usage']
        next unless usage.is_a?(Hash)

        value = usage['native_cost_usd']
        next unless value.is_a?(Numeric) && value.finite? && value >= 0

        source = usage['native_cost_source']
        NAMED_NATIVE_SOURCES.include?(source) ? source : 'pi'
      end.uniq
    end

    def keep_credit_reason?(provider, model, credits, group)
      credits || (provider == 'openai' && @rate_card.openai_model?(model) && !native_recorded?(group))
    end

    def blank_column
      { provider: nil, model: nil, routed: nil, effort: nil, billing: nil, credits: nil, api: nil, native: false,
        recorded_native: false, custom: false, credits_partial: false, api_partial: false }
    end
  end
end
