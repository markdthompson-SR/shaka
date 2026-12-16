# frozen_string_literal: true

require 'open3'
require_relative '../../../../skills/shaka/lib/shaka/configuration'
require_relative '../../../../skills/shaka/lib/shaka/review_attestation'
require_relative 'review_replay_fixture'

module Shaka
  module Evaluation
    # Names each arm's reviewer so `review run` gives a prompt comparison the settings entry each commit holds.
    module ReviewReplayReviewer
      private

      # `review run` gives a reviewer the settings of the entry its value names, and an entry that names a model
      # matches only CLI/MODEL. A prompt comparison runs one model, so each arm names it when its settings commit
      # has that entry. A model comparison keeps the bare CLI in both arms, so both take the same repository entry.
      def reviewer_values
        arms = %i[baseline candidate].to_h { |arm| [arm, @options.fetch(arm)] }
        return arms.transform_values { @reviewer } unless arms.values.map { |arm| arm.fetch(:model) }.uniq.one?

        arms.transform_values { |arm| reviewer_value(arm) }
      end

      # A model no CLI/MODEL value can spell names no entry, so it launches with --model.
      # The helper launches the model as the entry spells it, so a pin spelled another way would change the model.
      def reviewer_value(arm)
        model = arm.fetch(:model)
        pinned = spelled(model)
        entry = ReviewAttestation.entry(local_review_agents(arm.fetch(:criteria)), pinned) if pinned
        return @reviewer unless entry
        raise ArgumentError, "Settings commit #{arm.fetch(:criteria)} pins #{entry['model']}; use that spelling" unless
          entry['model'] == model

        pinned.to_s
      end

      def spelled(model)
        ReviewAttestation.parse("#{@reviewer}/#{model}")
      rescue Shaka::Error
        nil
      end

      # The entries as `review run` reads them at the settings commit, which the fixture copies unchanged.
      def local_review_agents(ref)
        git = ->(*arguments) { Open3.capture3(ReviewReplayFixture::GIT_ENVIRONMENT, 'git', *arguments) }
        return [] unless Configuration.contract_at_commit?(root: @source, ref:, git:)

        review = Configuration.review_at_commit(root: @source, ref:, git: 'git', capture: settings_reader, probe: git)
        review[RepositoryConfig::ReviewSchema::LOCAL_REVIEW_AGENTS]
      rescue Shaka::Error => e
        raise ArgumentError, e.message
      end

      def settings_reader
        lambda do |executable, *arguments|
          output, error, status = Open3.capture3(ReviewReplayFixture::GIT_ENVIRONMENT, executable, *arguments)
          raise ArgumentError, "Cannot read review settings: #{error.strip}" unless status.success?

          output
        end
      end
    end
  end
end
