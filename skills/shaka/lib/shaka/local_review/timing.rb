# frozen_string_literal: true

require_relative '../call_log'
require_relative '../review_attestation'

module Shaka
  # Retains timing without changing completion or reviewer-fallback rules.
  module LocalReviewTiming
    def run(setup_error: nil)
      reset_attempt
      result, timing = CallLog.measure(**@options.fetch(:setup_timing, {})) do
        with_requested_model(setup_error ? setup_failure(setup_error) : outcome)
      end
      timing['timeout_seconds'] = @validated_timeout_seconds if @validated_timeout_seconds
      retain_attempt(keep_round(result.merge(timing)))
    ensure
      tag_call_log
      finish_ledger
    end

    private

    def reset_attempt
      @options.delete(:reviewer_started)
      @attempted = false
      @validated_timeout_seconds = nil
      @attempt_ledger_id = nil
    end

    # Settings are final here: a checkpoint run has merged its trusted reviewer choices.
    def tag_call_log
      # A review value names its CLI; read it as every other reader does so the provider is the company.
      value = @options[:reviewer].to_s
      provider = ReviewAttestation.stored(value)&.provider || value.split('/').first
      CallLog.tag(head: @options[:head], repository: @options[:repository], provider:,
                  model: @options[:model], effort: @options[:effort])
    end

    # Timing covers setup, invocation and report validation, before local evidence retention.
    def keep_round(result)
      record_round(result)
    rescue Shaka::Error, SystemCallError, JSON::ParserError => e
      with_requested_model(setup_failure(e)).merge(result.slice('started_at', 'duration_ms', 'timeout_seconds'))
    end

    # A failed attempt never becomes a completed round. An unavailable ledger keeps timing
    # in the returned result and explicitly reports the retention gap without changing review status.
    def retain_attempt(result)
      return result unless @options[:ledger]

      tagged = @attempt_ledger_id ? result.merge('ledger_id' => @attempt_ledger_id) : result
      tagged = tagged.merge('reviewer_started' => true) if @options[:reviewer_started]
      ledger.record_attempt!(tagged)
      result.merge('attempt_log' => ledger.attempt_log, 'timing_retention' => 'retained')
    rescue Shaka::Error, SystemCallError, JSON::ParserError, ArgumentError, TypeError => e
      result.merge('timing_retention' => 'not_retained', 'timing_retention_reason' => e.message)
    end
  end
end
