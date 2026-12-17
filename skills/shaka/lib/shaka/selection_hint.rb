# frozen_string_literal: true

require_relative 'configuration/fingerprint/canonical'
require_relative 'error'
require_relative 'repository_config/validation'
require_relative 'review_attestation'

module Shaka
  # Binds a reviewer's selection hint to the settings source that supplied it so review launch
  # cannot attribute a hint from a different commit, preview, or private file.
  module SelectionHint
    TEAM = 'trusted/team'
    PRIVATE_MODES = %w[preview/local private/local].freeze
    WITHHELD = 'Withheld (private settings)'

    module_function

    def reference(mode:, ref:, reviewer:, hint:)
      return unless ref && hint && (mode == TEAM || PRIVATE_MODES.include?(mode))

      RepositoryConfig::Validation.reviewer_hint!(hint, 'reviewer hint')
      canonical = ReviewAttestation.canonical(reviewer)
      digest = Configuration::FingerprintCanonical.digest(
        'selection-hint', { 'mode' => mode, 'ref' => ref, 'reviewer' => canonical, 'hint' => hint }
      )
      "#{mode == TEAM ? 'public' : 'withheld'}:#{canonical}:#{digest[0, 32]}"
    end

    def attach(result, mode:, ref:)
      considered = result.fetch('considered')
      return considered unless ref && result.fetch('outcome') != 'same_model'

      chosen = result.fetch('reviewers')
      considered.map { |row| attach_row(row, chosen:, mode:, ref:) }
    end

    def attach_row(row, chosen:, mode:, ref:)
      return row unless row.key?('hint') && chosen.include?(row.fetch('reviewer'))

      hint_ref = reference(mode:, ref:, reviewer: row.fetch('reviewer'), hint: row.fetch('hint'))
      hint_ref ? row.merge('hint_ref' => hint_ref) : row
    end
    private_class_method :attach_row

    def source(resolved)
      _config, details, mode = resolved
      { mode:, ref: details[:preview_ref] || details[:trusted_ref] || details[:private_source]&.ref }
    end

    def preferences(identities, candidates)
      identities.map do |id|
        entry = ReviewAttestation.entry(candidates, id)
        raise Error, "--prefer needs a candidate with a hint: #{id}" unless entry&.key?('hint')

        ReviewAttestation.reviewer(entry)
      end
    end

    def resolve!(supplied, mode:, ref:, reviewer:, hint:)
      raise Error, '--used-hint requires --criteria-ref' unless ref

      expected = reference(mode:, ref:, reviewer:, hint:)
      unless expected && supplied == expected
        raise Error, '--used-hint does not match the current reviewer or settings; rerun shaka reviewer and reselect'
      end

      mode == TEAM ? hint : WITHHELD
    end
  end
end
