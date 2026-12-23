# frozen_string_literal: true

require_relative '../defaults'
require_relative '../error'

module Shaka
  class RepositoryConfig
    # Validates and merges prose_limits settings without loading publication prose parsers.
    module ProseLimitsSchema
      DEFAULTS = Defaults.fetch('prose_limits')

      module_function

      def validate!(limits)
        raise Error, 'prose_limits must be a mapping' unless limits.is_a?(Hash) && limits.keys.all?(String)

        unknown = limits.keys - DEFAULTS.keys
        raise Error, "unknown prose_limits key: #{unknown.first}" unless unknown.empty?

        limits.each do |key, value|
          raise Error, "prose_limits.#{key} must be a positive integer" unless value.is_a?(Integer) && value.positive?
        end
      end

      def resolve(limits)
        validate!(limits)
        DEFAULTS.merge(limits)
      end
    end
  end
end
