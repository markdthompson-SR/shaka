# frozen_string_literal: true

require_relative '../branch_name'
require_relative '../error'
require_relative '../repo_prefix'
require_relative '../review_prompt'
require_relative '../review_coverage'
require_relative 'branch_schema'
require_relative 'command_schema'
require_relative 'merge_schema'
require_relative 'opening_schema'
require_relative 'pr_description_schema'
require_relative 'project_guidance_schema'
require_relative 'prose_limits_schema'
require_relative 'high_risk_areas_schema'
require_relative 'wip_schema'
require_relative 'excluded_paths'
require_relative 'review_schema'
require_relative 'validation'

module Shaka
  class RepositoryConfig
    # Validates the complete version-one repository contract.
    class Schema
      include Validation

      REQUIRED = %w[version review merge].freeze
      OPTIONAL = %w[base_branch branches walkthrough wip pr_description repo_prefix prose_limits project_guidance
                    checkpoint high_risk_areas medium_risk_areas].freeze
      OPTIONAL_REVIEW_KEYS = [ReviewSchema::CI_REVIEW_JOBS, ReviewSchema::LOCAL_REVIEW_AGENTS, ReviewSchema::PROMPT_FILE,
                              ReviewSchema::CUSTOM_INSTRUCTIONS, ExcludedPaths::KEY,
                              ReviewSchema::LOCAL_REVIEW_COUNT, ReviewCoverage::KEY, ReviewLimit::KEY,
                              'ci_review_wait', 'startup_check'].freeze

      attr_reader :commands

      def initialize(root:, data:, available_commands: nil, candidate_commands: true, &prompt_validator)
        @root = root
        @data = data
        @available_commands = available_commands
        @candidate_commands = candidate_commands
        @prompt_validator = prompt_validator
        @config_path = Configuration::Paths::CONTRACT
      end

      def validate
        mapping!(@data, @config_path)
        reject_retired_root_keys
        keys!(@data, REQUIRED, OPTIONAL, @config_path)
        validate_header
        validate_commands
        # Validate pr_description.opening_check before review prompt collection reads its prompt_file.
        validate_optional
        ProjectGuidanceSchema.new(project_guidance).validate if @data.key?(ProjectGuidanceSchema::KEY)
        validate_review
        validate_merge
        ProseLimitsSchema.validate!(@data['prose_limits']) if @data.key?('prose_limits')
      end

      def opening_check
        @data.fetch('pr_description', {}).fetch('opening_check', {})
      end

      def project_guidance = ProjectGuidanceSchema.resolve(@data)

      private

      # base_branch is validated only when present. An absent key resolves to the
      # repository's default branch at runtime, which is valid by construction.
      def validate_header
        raise Error, 'version must be 1' unless @data['version'] == 1

        BranchName.explicit!(@data['base_branch'], label: 'base_branch', root: @root) if @data.key?('base_branch')
      end

      def validate_optional
        BranchSchema.new(@data['branches'], root: @root).validate if @data.key?('branches')
        WipSchema.new(@data['wip']).validate if @data.key?('wip')
        validate_description
        RepoPrefix.validate!(@data['repo_prefix']) if @data.key?('repo_prefix')
        validate_risk_areas
      end

      def validate_risk_areas
        [HighRiskAreasSchema, MediumRiskAreasSchema].each do |schema|
          schema.new(@data[schema::KEY]).validate if @data.key?(schema::KEY)
        end
      end

      def validate_description
        return unless @data.key?('pr_description')

        PrDescriptionSchema.new(@data['pr_description']).validate
      end

      def validate_commands
        @commands = CommandSchema.new(root: @root, available_commands: @available_commands,
                                      candidate_commands: @candidate_commands).validate
      end

      def validate_review
        validate_checkpoint
        review = ExcludedPaths.validated(mapping!(@data['review'], 'review'))
        ReviewSchema.retired!(review)
        ReviewSchema.renamed!(review)
        keys!(review, ['required'], OPTIONAL_REVIEW_KEYS, 'review')
        ReviewSchema.new(review).validate
        validate_review_options(review)
        local_prompt_files!(PostImplementationSchema.fold(@data)) unless @available_commands
      end

      def validate_review_options(review)
        if review.key?('startup_check')
          enum!(review['startup_check'], [true, false], 'review.startup_check must be true or false')
        end
        ReviewCoverage.validate!(review)
        count = ReviewSchema::LOCAL_REVIEW_COUNT
        positive_integer!(review[count], "review.#{count}") if review.key?(count)
      end

      def validate_checkpoint
        PostImplementationSchema.fold(@data)
        section = PostImplementationSchema::SECTION
        PostImplementationSchema.new(@data[section], label: section).validate if @data.key?(section)
      end

      # A trusted load checks the files in the commit's tree instead; see TrustedConfigSource.
      def local_prompt_files!(review)
        RepositoryConfig.prompt_files(review:, opening: opening_check, guidance: project_guidance).each do |label, path|
          next if @prompt_validator&.call(label, path)

          file = file!(path, label)
          error = ReviewPrompt.file_error(File.size(file)) { File.binread(file) }
          raise Error, "#{label} #{path} #{error}" if error
        end
      end

      def validate_merge
        MergeSchema.new(@data['merge']).validate
      end

      def reject_retired_root_keys
        if @data.key?('recovery')
          raise Error, 'recovery moved to wip.include_checkout_path; migrate the location setting before use'
        end

        retired = %w[protection trusted_actions plan].find { |key| @data.key?(key) }
        return unless retired

        raise Error, "#{retired} moved out of the seam; see skills/shaka/references/migration.md"
      end
    end
  end
end
