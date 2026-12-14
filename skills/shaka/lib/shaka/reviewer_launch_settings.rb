# frozen_string_literal: true

require_relative 'error'
require_relative 'reviewer_settings'
require_relative 'repository_config/review_schema'
require_relative 'local_review/openrouter'

module Shaka
  # The settings checks a local review makes before it launches. Fallback eligibility uses the
  # same checks, so a machine entry the run would refuse never fills a slot.
  module ReviewerLaunchSettings
    module_function

    # Raises naming the first setting the run would refuse.
    def check!(identity, model:, effort:)
      OpenrouterReview.validate!({ model:, effort: }) if identity == 'deepseek/openrouter'
      raise Error, '--model is required for xai/grok' if identity == 'xai/grok' && model.to_s.empty?

      RepositoryConfig::ReviewSchema.effort_level!(effort, '--effort') if effort
      ReviewerSettings.refuse!(ReviewerSettings.notices(identity, model:, effort:))
    end

    # Why the run would refuse these settings, or nil when it would start.
    def refusal(identity, model:, effort:)
      check!(identity, model:, effort:)
      nil
    rescue Error => e
      e.message
    end
  end
end
