# frozen_string_literal: true

require_relative '../error'

module Shaka
  # Identifies the orchestration host independently of its coding agent.
  module T3Code
    MARKERS = %w[T3CODE_THREAD_ID T3CODE_DESKTOP_HOST_SCOPE T3CODE_CLI_PATH T3_ACP_MCP_ENDPOINT].freeze
    CLEAR_ENV = MARKERS.to_h { |key| [key, nil] }.freeze

    module_function

    def active?(env)
      MARKERS.any? { |key| !env[key].to_s.empty? }
    end

    def check_wip!(wip, env)
      return unless wip.is_a?(Hash) && env && active?(env)
      unless wip['thread'].to_s.strip == 'UNKNOWN'
        raise Error, 'WIP chat link is unavailable in T3 Code. Publish UNKNOWN.'
      end

      host = wip['owner'].to_s.split('·', -1)[1]&.strip
      return if [nil, 'UNKNOWN', 'T3 Code'].include?(host)

      raise Error, 'Use T3 Code as the WIP host instead of the inner provider.'
    end
  end
end
