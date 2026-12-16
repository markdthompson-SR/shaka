# frozen_string_literal: true

require_relative '../error'
require_relative '../post_implementation_report'
require_relative '../publication/intent_verification'
require_relative '../publication/risk_review'
require_relative '../publication/skills_used'

module Shaka
  # The checkpoint reads the description content, so it judges exactly what the maintainer reads.
  module PostImplementationPacket
    # Only these are the checkpoint's own; the description already states the problem, scope, and proof.
    OWN = %w[audience repair_history].freeze
    WRITTEN_TWICE = %w[problem outcome validation].freeze

    module_function

    def build(content)
      raise Error, 'Checkpoint content must be the description content object' unless content.is_a?(Hash)

      validate_description!(content)
      own = own(content['checkpoint'])
      content.slice('summary', 'intent', 'verification')
             .merge('skills_used' => content['skills_used'] || [])
             .merge(own.slice(*OWN, 'evidence'))
    end

    def validate_description!(content)
      written_twice!(content)
      IntentVerification.render(content.except('wip'))
      # Flagged code and a risk record render under Risk and review, which applies their shape checks.
      RiskReview.render(content, nil)
      SkillsUsed.new(content['skills_used']).detail
      raise Error, 'Checkpoint content needs a non-empty summary' unless text?(content['summary'])
    end

    def written_twice!(content)
      stale = content.keys & WRITTEN_TWICE
      raise Error, "Checkpoint content states #{stale.join(', ')} in intent and verification instead" if stale.any?
    end

    # An optional evidence list carries what the description has no place for, such as instruction growth.
    def own(checkpoint)
      raise Error, "Checkpoint content needs checkpoint #{OWN.join(' and ')} as non-empty strings" unless
        checkpoint.is_a?(Hash) && OWN.all? { |key| text?(checkpoint[key]) }

      evidence = checkpoint.fetch('evidence', [])
      raise Error, 'Checkpoint evidence must be a list of non-empty strings' unless
        evidence.is_a?(Array) && evidence.all? { |entry| text?(entry) }

      checkpoint
    end

    def text?(value) = PostImplementationReport.text?(value)
  end
end
