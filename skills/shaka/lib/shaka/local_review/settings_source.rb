# frozen_string_literal: true

require_relative '../configuration'
require_relative '../selection_hint'

module Shaka
  # Selects the one settings source a local review or checkpoint reads.
  module LocalReviewSettingsSource
    private

    # The agent passes the hint_ref from `shaka reviewer`; verify it against the resolved settings source.
    def selection_hint(agent)
      SelectionHint.resolve!(@options[:used_hint],
                             mode: settings_mode, ref: settings_ref,
                             reviewer: reviewer_identity, hint: agent&.fetch('hint', nil))
    end

    def trusted_review
      return @trusted_review if defined?(@trusted_review)

      ref = @options[:criteria_ref]
      @trusted_review = (trusted_review_settings(ref) if ref && trusted_seam?(ref))
    end

    # Keep the preview ref pinned once read so stopping a preview mid-run cannot change disclosure rules.
    def preview_ref
      return @preview_ref if defined?(@preview_ref)

      @preview_ref = if @options[:validated_config]
                       @options.dig(:validated_source, :preview_ref)
                     else
                       @options[:criteria_ref] && Configuration::SettingsPreview.ref(root:)
                     end
    end

    # Repository instructions stay trusted; explicit selection replaces configuration.
    def settings_ref
      return unless @options[:criteria_ref]
      return preview_ref || @options[:validated_config].sha || @options[:criteria_ref] if @options[:validated_config]

      preview_ref || @options[:criteria_ref]
    end

    def settings_mode
      return @options.dig(:validated_source, :mode) if @options.dig(:validated_source, :mode)
      return 'preview/local' if preview_ref
      return 'trusted/team' if effective_review && !@individual_review

      'private/local' if @individual_review
    end

    # One source per task: a selected settings PR, else shared settings on the default branch,
    # else complete individual settings. Individual settings never join a shared source.
    def effective_review
      return @effective_review if defined?(@effective_review)

      @effective_review = if (config = @options[:validated_config])
                            @individual_review = config.sha.nil?
                            config.review
                          elsif preview_ref
                            trusted_review_settings(preview_ref)
                          else
                            trusted_review || individual_review
                          end
    end

    # Reached only without shared settings; a private tree beside shared settings is never complete.
    def individual_review
      ref = @options[:criteria_ref]
      return unless ref

      source = Configuration.private_source(root:, ref:)
      return unless source.status == 'complete'

      @individual_review = true
      source.candidate_config.review
    end

    # Reads only the review section, so the rest of the seam need not be valid for a review to run;
    # `shaka seam check` validates the whole contract.
    def trusted_review_settings(ref)
      Configuration.review_at_commit(root:, ref:, git: git_executable, capture: method(:capture),
                                     probe: method(:bounded_git))
    end

    # A commit without either configuration keeps the default instructions; invalid sources fail closed.
    def trusted_seam?(ref)
      Configuration.contract_at_commit?(root:, ref:, git: method(:bounded_git))
    end
  end
end
