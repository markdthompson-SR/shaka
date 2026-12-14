# frozen_string_literal: true

require_relative '../error'
require 'cgi'

module Shaka
  # A maintainer's absolute task limit survives retries and overlapping continuation prompts.
  class LocalReviewBudget
    def self.validate_options!(options)
      selected = options.values_at(:max_review_executions, :budget_reason)
      return if selected.all?(&:nil?)

      raise Error, '--max-review-executions and --budget-reason require --ledger' unless options[:ledger]

      limit, reason = selected
      raise Error, '--max-review-executions must be a positive integer' unless limit.to_s.match?(/\A[1-9]\d*\z/)
      raise Error, '--budget-reason must explain the maintainer authorization' unless
        valid_reason?(reason)
    end

    def self.valid_reason?(reason)
      reason.is_a?(String) && !reason.strip.empty? && reason.bytesize <= 2000 && !reason.match?(/[\r\n]/)
    end

    def self.record_from(content, completed:)
      new(content['task_budget'], completed:).record if content.key?('task_budget')
    end

    def self.notice(stored, completed:, describe_slots: false)
      return [] if stored.nil?

      record = new(stored, completed:).record
      unit = describe_slots ? 'execution slots used.' : 'review starts, including failed launches.'
      ["**Task review budget:** #{record['used']} of #{record['limit']} #{unit} " \
       "#{CGI.escapeHTML(record['reason'])}"]
    end

    def initialize(stored, completed:, limit: nil, reason: nil)
      raise Error, 'Task review budget cannot be lower than its consumed starts.' if
        stored.nil? && limit.is_a?(Integer) && limit < completed

      @record = stored || { 'limit' => limit, 'used' => completed, 'reason' => reason }
      validate!(completed)
      return unless limit

      raise Error, 'Task review budget cannot be lower than its consumed starts.' if limit < @record['used']

      @record = @record.merge('limit' => limit, 'reason' => reason)
    end

    attr_reader :record

    def limit = record.fetch('limit')

    def exhausted? = record.fetch('used') >= limit

    def check_available!
      return unless exhausted?

      raise LocalReviewLedger::RoundCap,
            "Task review execution budget (#{limit}) reached; reassess before reviewing."
    end

    def consume!
      check_available!
      @record = record.merge('used' => record.fetch('used') + 1)
    end

    private

    def validate!(completed)
      return if valid_shape? && valid_counts?(completed) && self.class.valid_reason?(record['reason'])

      raise Error, 'Invalid task review budget; preserve the ledger and recover its recorded authorization.'
    end

    def valid_shape?
      record.is_a?(Hash) && record.keys.sort == %w[limit reason used] &&
        record['limit'].is_a?(Integer) && record['limit'].positive?
    end

    def valid_counts?(completed)
      record['used'].is_a?(Integer) && record['used'] >= completed && record['used'] <= record['limit']
    end
  end

  # Applies the recorded task limit without changing repository policy or losing spent slots.
  module LocalReviewLedgerBudget
    def max_rounds(default)
      stored = LocalReviewBudget.record_from(data, completed: rounds.size)
      return stored.fetch('limit') if stored

      default == :recorded ? RepositoryConfig::ReviewLimit.from(data) : default
    end

    private

    def with_round_limit(limit)
      limit ? data.merge('local_max_rounds' => limit) : data.except('local_max_rounds')
    end

    # Both limits must survive refusal after setup, even with a recorded defect still open.
    def check_limits!(base, head, max_rounds, budget)
      if budget
        save_task_budget(base, budget) if budget.exhausted?
        budget.check_available!
      elsif head != last_head
        check_cap!(self.max_rounds(max_rounds))
      end
    end

    def check_cap!(max_rounds)
      return unless max_rounds
      return if rounds.map { |round| round['head'] }.uniq.size < max_rounds

      write(data.merge('local_max_rounds' => max_rounds))
      raise LocalReviewLedger::RoundCap,
            "Local review round cap (#{max_rounds}) reached; reassess the task before pushing."
    end

    def task_budget(base, selection)
      stored = LocalReviewBudget.record_from(data, completed: rounds.size)
      return unless stored || selection

      check_budget_adoption!(base, stored, selection)
      budget = LocalReviewBudget.new(stored, completed: rounds.size, **(selection || {}))
      budget.check_available! if budget.record == stored
      budget
    end

    def check_budget_adoption!(base, stored, selection)
      raise Error, 'Task review budget belongs to another base; preserve this ledger.' if
        stored && data['base'] != base

      check_nothing_running! if selection && !stored
    end

    def save_task_budget(base, budget)
      write(data.merge('base' => base, 'task_budget' => budget.record, 'local_max_rounds' => budget.limit)) if budget
    end
  end
end
