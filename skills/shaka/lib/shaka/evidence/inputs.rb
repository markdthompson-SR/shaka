# frozen_string_literal: true

require_relative '../configuration'
require_relative '../configuration/fingerprint'
require_relative '../doctor/installation_identity'
require_relative 'public_settings'
require_relative 'relevant_code'

module Shaka
  module Evidence
    # Resolve the same private or trusted configuration used by an operation.
    class Inputs
      class TeamSettingsError < Error; end

      def self.capture(root:, ref:, repository:, task_overrides: {}, source: resolve_source(root, ref))
        config, selected, kind = source
        installation = Doctor::InstallationIdentity.read
        fingerprint = Configuration::Fingerprint.build(
          root:, effective_settings: effective_settings(config, root:, ref:, selected:, task_overrides:), repository:,
          installation: RelevantCode.identity(installation), **selected
        )
        snapshot = PublicSettings.capture(config:, kind:, ref:, task_overrides:, installation:)
        [config, fingerprint.to_h, kind, snapshot]
      end

      def self.effective_settings(config, root:, ref:, selected:, task_overrides:)
        settings = config.to_h.merge('task_overrides' => task_overrides)
        team = selected[:preview_ref] ? team_excluded_paths(root:, ref:) : []
        return settings if team.empty?

        review = settings.fetch('review', {})
        combined = (team + Array(review['local_excluded_paths'])).uniq
        settings.merge('review' => review.merge('local_excluded_paths' => combined))
      end

      def self.team_excluded_paths(root:, ref:)
        Configuration.team_excluded_paths(root:, ref:)
      rescue Error => e
        raise TeamSettingsError, e.message
      end
      private_class_method :effective_settings, :team_excluded_paths

      def self.resolve_source(root, ref)
        Configuration.resolve_source(root:, ref:)
      end
    end
  end
end
