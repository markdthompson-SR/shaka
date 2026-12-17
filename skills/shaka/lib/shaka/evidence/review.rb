# frozen_string_literal: true

require 'open3'
require_relative '../workflow_version'
require_relative '../local_review/path_guard'
require_relative '../configuration/machine_reviewers'
require_relative '../review_attestation'
require_relative '../review_coverage'
require_relative 'candidate_tree'
require_relative 'inputs'
require_relative 'result'

module Shaka
  module Evidence
    # Adds content and settings identities to the review runner's result.
    class Review
      def self.start(options, action:)
        return unless options[:settings_ref]

        usage = "See shaka review #{action} --help."
        raise Error, "--repository is required with --settings-ref. #{usage}" unless options[:repository]
        raise Error, "--root is required with --settings-ref. #{usage}" unless options[:root]

        align_refs!(options) if action == 'run'
        root = safe_root(options[:root])
        new(root:, ref: options[:settings_ref], repository: options[:repository], action:, options:).tap do |capture|
          options.merge!(capture.capture_before)
        end
      end

      def self.safe_root(root)
        return unless root

        File.realpath(root).tap do |dir|
          ENV['PATH'] = LocalReviewPathGuard.safe_path(ENV.fetch('PATH', ''), candidate_root: dir, drop_candidate: true)
        end
      end

      def self.align_refs!(options)
        return unless options[:settings_ref]
        if options[:criteria_ref] && options[:criteria_ref] != options[:settings_ref]
          raise Error, 'Review criteria and settings refs must match'
        end

        options[:criteria_ref] ||= options[:settings_ref]
      end

      def initialize(root:, ref:, repository:, action:, options:)
        @root = File.realpath(root)
        @ref = ref
        @repository = repository
        @action = action
        @task_overrides = { 'reviewer' => options[:reviewer]&.downcase,
                            'model' => options[:model], 'effort' => options[:effort] }.compact
      end

      # The model and effort this machine fills in for the reviewer, by the rule the run applies.
      # Evidence checks replay these recorded values instead of reading another machine's list.
      def machine_values(review)
        reviewer = task_reviewer
        machine = reviewer && Configuration::MachineReviewers.for_checkout(@root)
        return {} unless machine

        applied(machine, review, reviewer).transform_keys { |key| "machine_#{key}" }
      end

      # A fresh host report ran no CLI, so a check records no fallback's values.
      def applied(machine, review, reviewer)
        machine.values_for(review&.fetch('local_review_agents', nil), reviewer,
                           model: @task_overrides['model'], covered: machine.class.covered(review),
                           fallback: @action == 'run')
               .reject { |key, _| @task_overrides.key?(key) }
      end

      # The runner parses --reviewer the same way, so the two pick the same entry; a value it refuses fills nothing.
      def task_reviewer
        value = @task_overrides['reviewer']
        value && ReviewAttestation.parse(value)
      rescue Error
        nil
      end

      def capture_before
        @candidate_before = CandidateTree.capture(root: @root)
        @dirty_before = dirty?
        source = Inputs.resolve_source(@root, @ref)
        inputs = { root: @root, ref: @ref, repository: @repository, source: }
        config, shared = Inputs.capture(**inputs)
        @task_overrides.merge!(machine_values(config.review))
        _, @settings_before, @source_kind, @public_settings = Inputs.capture(**inputs, task_overrides: @task_overrides)
        raise Error, 'Review settings changed during setup. Retry the review.' unless
          Configuration::SettingsPreview.ref(root: @root) == source[1][:preview_ref]

        ledger_options(source, shared)
      end

      def finish(result)
        candidate_after = CandidateTree.capture(root: @root)
        _config, settings_after, source_kind_after = Inputs.capture(root: @root, ref: @ref,
                                                                    repository: @repository,
                                                                    task_overrides: @task_overrides)
        head = result['head']
        commit_tree = Result.commit_tree(@root, head) if head&.match?(Result::SHA)
        changed = candidate_after != @candidate_before || settings_after != @settings_before ||
                  source_kind_after != @source_kind
        result.merge(result_fields(candidate_after, settings_after, commit_tree, changed))
      end

      private

      # Rounds on one commit share a settings identity and a snapshot of configured coverage.
      def ledger_options(source, shared)
        config, details, mode = source
        @review_policy = { ReviewCoverage::KEY => ReviewCoverage.setting(config.review, ReviewCoverage::KEY),
                           ReviewCoverage::COUNT => ReviewCoverage.count(config.review) }
        components = shared['components'].except('source')
        { ledger_settings: Configuration::FingerprintCanonical.digest('ledger-settings', components),
          review_policy: @review_policy, validated_config: config,
          validated_source: { mode:, preview_ref: details[:preview_ref] } }
      end

      def result_fields(candidate_after, settings_after, commit_tree, changed)
        { 'public_settings' => @public_settings, 'review_policy' => @review_policy,
          'kind' => 'review', 'tested_tree' => commit_tree,
          'settings' => @settings_before,
          'candidate_tree_before' => @candidate_before, 'candidate_tree_after' => candidate_after,
          'settings_after' => settings_after, 'inputs_changed' => changed,
          'review_provisional' => @dirty_before || @candidate_before != commit_tree,
          'repository' => @repository, 'source_ref' => @ref, 'source_kind' => @source_kind,
          'task_overrides' => @task_overrides,
          'settings_basis' => @action == 'run' ? 'observed_during_review' : 'observed_at_review_check' }
      end

      def dirty?
        output, error, status = Open3.capture3(WorkflowVersion::GIT_ENVIRONMENT, 'git', '-C', @root,
                                               'status', '--porcelain', '-z')
        raise Error, "Cannot inspect review checkout: #{error.strip}" unless status.success?

        !output.empty?
      end
    end
  end
end
