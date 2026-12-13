# frozen_string_literal: true

require_relative '../doctor/installation_identity'
require_relative '../configuration/paths'
require_relative '../review_attestation'

module Shaka
  module Evidence
    # This projection is recorded at the operation, not reconstructed for an earlier check.
    # No paths, arbitrary strings, private content, or component hashes enter it.
    module PublicSettings
      ENUMS = {
        'source' => %w[private/local preview/local trusted/team],
        'installation.source' => %w[revision development antigravity_plugin uninstalled],
        'merge.preference' => %w[ask auto],
        'merge.auto_merge_max_risk' => %w[low medium],
        'merge.private_trial_default' => %w[ask],
        'review.required' => %w[always meaningful_changes none],
        'review.ci_review_wait' => %w[none one all],
        'overrides.command' => %w[setup test validate validate_local trigger_hosted_ci],
        'overrides.effort' => %w[none minimal low medium high xhigh max ultra],
        'overrides.machine_effort' => %w[none minimal low medium high xhigh max ultra],
        'opening_check.reviewer' => %w[anthropic/claude openai/codex xai/grok deepseek/openrouter google/gemini],
        'opening_check.effort' => %w[none minimal low medium high xhigh max ultra]
      }.freeze
      BOOLEANS = %w[wip.include_checkout_path opening_check.enabled
                    pr_description.show_shaka_credit pr_description.show_human_comments].freeze
      NUMBERS = %w[merge.limits.max_changed_files merge.limits.max_changed_lines merge.limits.max_commits
                   prose_limits.max_sentence_words prose_limits.max_paragraph_words prose_limits.max_description_words
                   prose_limits.words_per_changed_line pr_description.max_human_comments].freeze
      REDACTED = %w[commands paths review.prompts review.ci_review_jobs merge.required_checks branches base_branch
                    overrides.arguments overrides.model overrides.machine_model opening_check.model local_changes
                    defaults_changed].freeze
      FIELDS = (ENUMS.keys + BOOLEANS + NUMBERS + REDACTED +
                %w[overrides.reviewer source.revision source.configuration installation.version
                   installation.revision]).freeze

      module_function

      def capture(config:, kind:, ref:, task_overrides:, installation: Doctor::InstallationIdentity.read)
        snapshot = setting_values(config.to_h)
        snapshot.merge!(source_values(kind, ref), installation_values(installation))
        task_overrides.each { |key, value| snapshot["overrides.#{key}"] = value }
        snapshot['merge.private_trial_default'] = 'ask' if kind == 'private/local'
        REDACTED.each { |field| snapshot[field] = 'REDACTED' }
        snapshot['defaults_changed'] = 'UNKNOWN'
        sanitize(snapshot)
      end

      def setting_values(values)
        (ENUMS.keys + BOOLEANS + NUMBERS).to_h { |field| [field, values.dig(*field.split('.'))] }
      end

      def source_values(kind, ref)
        { 'source' => kind, 'source.revision' => ref,
          'source.configuration' => kind }
      end

      def installation_values(installation)
        revision = 'REDACTED'
        revision = installation.dig('source', 'revision') if
          installation.dig('source', 'repository') == 'shakacode/shaka'
        { 'installation.source' => installation.dig('source', 'kind'),
          'installation.version' => installation['version'], 'installation.revision' => revision }
      end

      # The installed revision moves with every update; the fingerprint decides whether that update matters.
      def binding_reasons(snapshot, current, source_ref)
        return [] unless snapshot

        moving = %w[source.revision installation.revision]
        unchanged = snapshot.is_a?(Hash) && snapshot.except(*moving) == current.except(*moving) &&
                    snapshot['source.revision'] == source_ref
        unchanged ? [] : ['public settings snapshot differs from settings checked']
      end

      # Reapply the allowlist at publication: result JSON is data, never markup.
      def sanitize(snapshot)
        FIELDS.to_h { |field| [field, safe(field, snapshot.is_a?(Hash) ? snapshot[field] : nil)] }
      end

      VALIDATORS = {
        **ENUMS.transform_values { |values| ->(value) { values.include?(value) } },
        **BOOLEANS.to_h { |field| [field, ->(value) { [true, false].include?(value) }] },
        **NUMBERS.to_h { |field| [field, ->(value) { value.is_a?(Integer) && value.between?(0, 1_000_000) }] },
        # Two models on one CLI are two reviewers, so the value keeps a model that follows the reviewer-name rule.
        'overrides.reviewer' => lambda do |value|
          ReviewAttestation.parse(value).to_s == value
        rescue Error
          false
        end,
        'source.revision' => ->(value) { value.to_s.match?(/\A[0-9a-f]{40}(?:[0-9a-f]{24})?\z/) },
        'installation.revision' => ->(value) { value.to_s.match?(/\A[0-9a-f]{40}(?:[0-9a-f]{24})?\z/) },
        'source.configuration' => ->(value) { %w[ABSENT private/local preview/local trusted/team].include?(value) },
        'installation.version' => lambda do |value|
          value.to_s.match?(/\A\d+\.\d+\.\d+(?:[.-](?:pre|rc|beta|alpha)[.-]?\d+)*\z/)
        end
      }.freeze

      def safe(field, value)
        return 'UNKNOWN' if value.nil? || value == 'UNKNOWN'
        return 'REDACTED' if value == 'REDACTED' || REDACTED.include?(field)

        value = canonical_value(field, value)
        VALIDATORS[field]&.call(value) ? value : 'REDACTED'
      end

      def canonical_value(field, value)
        return value unless value.is_a?(String) && field.end_with?('.reviewer')
        return ReviewAttestation.stored(value)&.to_s || value if field == 'overrides.reviewer'

        value.split('/', -1).map { |part| part.strip.downcase }.join('/')
      end
    end
  end
end
