# frozen_string_literal: true

module Shaka
  # Commands that parse their own arguments, with the operations each takes as its second word.
  # The helper dispatches through this table and lists it in its usage banner.
  # Each entry loads its implementation on demand with a literal start-of-line require_relative
  # so the test selector still sees every reachable file statically.
  module Subcommands
    # Holds a lazy or static operations list alongside the command runner.
    class Entry
      attr_reader :run

      def initialize(operations:, run:)
        @operations = operations
        @run = run
      end

      def operations
        @operations = @operations.call if @operations.respond_to?(:call)
        @operations
      end
    end

    def self.entry(operations = [].freeze, &run) = Entry.new(operations:, run:)

    def self.lazy(operations: nil)
      resolved = operations ? -> { resolve_operations(yield, operations) } : [].freeze
      Entry.new(operations: resolved, run: ->(arguments) { yield.run(arguments) })
    end

    def self.resolve_operations(target, constant)
      value = target.const_get(constant)
      value.is_a?(Hash) ? value.keys : value
    end

    # Subcommands whose second word selects an operation.
    module Operational
      TABLE = {
        'branch' => Subcommands.lazy(operations: :OPERATIONS) do
          require_relative 'branch_head/command'
          BranchHead::Command
        end,
        'configure' => Subcommands.lazy(operations: :OPERATIONS) do
          require_relative 'configure_settings'
          ConfigureSettings
        end,
        'evidence' => Subcommands.lazy(operations: :ACTIONS) do
          require_relative 'evidence/command'
          Evidence::Command
        end,
        'post-implementation' => Subcommands.lazy(operations: :ACTIONS) do
          require_relative 'post_implementation'
          PostImplementation
        end,
        'pr-record' => Subcommands.lazy(operations: :OPERATIONS) do
          require_relative 'pr_record_report'
          PrRecordReport
        end,
        'prompt' => Subcommands.lazy(operations: :OPERATIONS) do
          require_relative 'prompt_show'
          PromptShow
        end,
        'repos' => Subcommands.lazy(operations: :OPERATIONS) do
          require_relative 'repos'
          Repos
        end,
        'review' => Subcommands.lazy(operations: :ACTIONS) do
          require_relative 'local_review'
          LocalReview
        end,
        'seam' => Subcommands.lazy(operations: :OPERATIONS) do
          require_relative 'seam'
          Seam
        end,
        'timings' => Subcommands.lazy(operations: :OPERATIONS) do
          require_relative 'timings_report'
          TimingsReport
        end,
        'trial' => Subcommands.lazy(operations: :ACTIONS) do
          require_relative 'trial/command'
          Trial::Command
        end,
        'usage' => Subcommands.entry(%w[publish collect]) do |arguments|
          require_relative 'usage/journal_command'
          UsageJournalCommand.dispatch(arguments)
        end
      }.freeze
    end

    # Single-action subcommands with no operation word.
    module Direct
      TABLE = {
        'checkpoint' => Subcommands.lazy do
          require_relative 'checkpoint'
          Checkpoint
        end,
        'claim' => Subcommands.lazy do
          require_relative 'claim'
          Claim
        end,
        'claude-stop-hook' => Subcommands.lazy do
          require_relative 'hosts/claude_stop_hook'
          ClaudeStopHook
        end,
        'companions' => Subcommands.lazy do
          require_relative 'companions/command'
          Companions::Command
        end,
        'doctor' => Subcommands.lazy do
          require_relative 'doctor'
          Doctor
        end,
        'enforcement' => Subcommands.lazy do
          require_relative 'enforcement'
          Enforcement
        end,
        'finish' => Subcommands.lazy do
          require_relative 'finish/command'
          Finish::Command
        end,
        'finish-check' => Subcommands.lazy do
          require_relative 'finish_check/command'
          FinishCheck::Command
        end,
        'guidance' => Subcommands.lazy do
          require_relative 'guidance'
          Guidance
        end,
        'help' => Subcommands.lazy do
          require_relative 'help'
          Help
        end,
        'install' => Subcommands.entry do |arguments|
          require_relative 'install/command'
          Install::Command.new(File.expand_path('../../../..', __dir__), program: 'shaka install').run(arguments)
        end,
        'issue-create' => Subcommands.lazy do
          require_relative 'issue_create'
          IssueCreate
        end,
        'opening-verdict' => Subcommands.lazy do
          require_relative 'opening_verdict_command'
          OpeningVerdictCommand
        end,
        'prefix' => Subcommands.lazy do
          require_relative 'prefix'
          Prefix
        end,
        'recommendation' => Subcommands.lazy do
          require_relative 'recommendation'
          Recommendation
        end,
        'review-prompt' => Subcommands.lazy do
          require_relative 'review_prompt'
          ReviewPrompt
        end,
        'reviewer' => Subcommands.lazy do
          require_relative 'reviewer'
          Reviewer
        end,
        'stalls' => Subcommands.lazy do
          require_relative 'stalls/command'
          Stalls::Command
        end,
        'ui-check' => Subcommands.lazy do
          require_relative 'ui_check'
          UiCheck
        end,
        'update-check' => Subcommands.lazy do
          require_relative 'update_check'
          UpdateCheck
        end,
        'work' => Subcommands.lazy do
          require_relative 'work'
          Work
        end,
        'workflow' => Subcommands.lazy do
          require_relative 'workflow'
          Workflow
        end
      }.freeze
    end

    TABLE = Operational::TABLE.merge(Direct::TABLE).sort.to_h.freeze

    # One banner line per command, naming its operations.
    def self.usage_lines
      TABLE.map { |name, entry| "shaka #{name} #{entry.operations.join('|')}".rstrip }
    end
  end
end
