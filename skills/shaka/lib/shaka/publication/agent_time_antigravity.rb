# frozen_string_literal: true

require 'json'

module Shaka
  # Reads Antigravity transcript steps for AgentTimeReader: USER_INPUT opens turns,
  # PLANNER_RESPONSE queues its tool call categories, and GENERIC steps supply each call's
  # start and completion times. Only timestamps, step types, and tool categories are kept;
  # prompt, thinking, command, and tool output text never leave this module.
  module AgentTimeAntigravity
    AntigravityStep = Struct.new(:type, :at, :completed_at, :prompted, :categories)
    GENERIC_TIMESTAMPS = /\ACreated At: [^\r\n]+\r?\nCompleted At: ([^\r\n]+)/

    private

    def read_record(record)
      antigravity_record?(record) ? collect_antigravity(record) : visit(record, time(record['timestamp']))
    end

    def antigravity_record?(record)
      index = record['step_index']
      index.is_a?(Integer) && index >= 0 && record['type'].is_a?(String) && record.key?('created_at')
    end

    def collect_antigravity(record)
      at = time(record['created_at'])
      return unless at

      type = record['type']
      completed = type == 'GENERIC' ? antigravity_completed_at(record['content'], at) : nil
      prompted = record['source'].nil? || record['source'] == 'USER_EXPLICIT'
      categories = type == 'PLANNER_RESPONSE' ? antigravity_categories(record['tool_calls']) : []
      (@antigravity_steps ||= {})[record['step_index']] = AntigravityStep.new(type, at, completed, prompted, categories)
    end

    def replay_antigravity
      return unless @antigravity_steps

      @pending_antigravity = {}
      @antigravity_steps.sort.each { |index, step| visit_antigravity(index, step) }
    end

    def visit_antigravity(index, step)
      @before = @since && step.at < @since
      case step.type
      when 'USER_INPUT' then antigravity_user(step)
      when 'PLANNER_RESPONSE' then antigravity_planner(index, step)
      when 'GENERIC' then antigravity_generic(index, step)
      when 'CHECKPOINT' then antigravity_checkpoint(step)
      end
    end

    def antigravity_user(step)
      @pending_antigravity.clear
      @open.clear
      @ended = false
      return if @before || (!@turns.empty? && step.at < @turns.last.to)

      start_turn(step.at, prompted: step.prompted)
    end

    # Each tool call in a planner response at `index` maps to the GENERIC step at `index + 1 + offset`.
    # Keying by step_index prevents a malformed or missing GENERIC line from shifting later categories.
    def antigravity_planner(index, step)
      close_antigravity_open(step.at)
      @pending_antigravity = step.categories.each_with_index.filter_map do |category, offset|
        [index + 1 + offset, category] if category
      end.to_h
      antigravity_planner_turn(step)
      @ended = step.categories.empty?
    end

    def antigravity_planner_turn(step)
      return if @before

      start_turn(step.at, prompted: false) if @turns.empty? || @ended
      @turns.last.to = [@turns.last.to, step.at].max
    end

    def antigravity_generic(index, step)
      category = @pending_antigravity.delete(index)
      return antigravity_stray_generic(step) unless category

      key = "ag:#{index}"
      @open[key] = [step.at, category]
      extend_antigravity_turn(step.at)
      return unless step.completed_at

      close_call(key, step.completed_at)
      extend_antigravity_turn(step.completed_at)
    end

    def antigravity_stray_generic(step)
      return if @ended

      extend_antigravity_turn(step.at)
      extend_antigravity_turn(step.completed_at) if step.completed_at
    end

    def antigravity_checkpoint(step)
      close_antigravity_open(step.at)
      @pending_antigravity.clear
      extend_antigravity_turn(step.at) unless @ended
    end

    def close_antigravity_open(at) = @open.each_key.to_a.each { |key| close_call(key, at, inferred: true) }

    def extend_antigravity_turn(at)
      return if @since && at < @since

      start_turn(at, prompted: false) if @turns.empty?
      @turns.last.to = [@turns.last.to, at].max
    end

    def antigravity_completed_at(content, at)
      return unless content.is_a?(String)

      finished = time(content[GENERIC_TIMESTAMPS, 1])
      finished if finished && finished >= at
    end

    def antigravity_categories(tool_calls)
      return [] unless tool_calls.is_a?(Array)

      tool_calls.map do |call|
        next unless call.is_a?(Hash) && call['name'].is_a?(String)

        ToolCategory.call(call['name'], antigravity_command(hash(call['args'])))
      end
    end

    # Antigravity stores run_command's CommandLine as a JSON-encoded string literal.
    def antigravity_command(args)
      raw = args['CommandLine'] || args['command'] || args['cmd']
      return unless raw.is_a?(String)
      return raw unless raw.start_with?('"')

      parsed = JSON.parse(raw)
      parsed.is_a?(String) ? parsed : raw
    rescue JSON::ParserError
      raw
    end
  end
end
