# frozen_string_literal: true

require 'digest'
require_relative '../publication/agent_time_reader'
require_relative '../publication/agent_time'
require_relative 'antigravity_usage'
require_relative 'claude_usage'
require_relative 'codex_usage'
require_relative 'publisher_attribution'

module Shaka
  # The agent time of the chat session running a description update, read from that session's own
  # Claude Code, Codex, or Antigravity transcript. Publication only renders the totals and keeps
  # the wait times, so the transcript readers stay out of it.
  module AgentTimeSession
    READERS = { 'Claude Code' => ClaudeUsage, 'Codex' => CodexUsage,
                'Antigravity' => AntigravityTranscript }.freeze
    HOSTS = { 'CLAUDE_CODE_SESSION_ID' => 'Claude Code', 'CODEX_THREAD_ID' => 'Codex',
              'ANTIGRAVITY_CONVERSATION_ID' => 'Antigravity' }.freeze

    module_function

    # Adds the running session's totals under `agent_time_current`; publication merges them with carried sessions.
    def attach(timeline, pull, env: ENV)
      return timeline unless timeline && pull

      fresh = current(timeline['task_started_at'] || timeline['first_commit'], env, pull)
      fresh ? timeline.merge('agent_time_current' => fresh) : timeline
    end

    # A rendering preview uses the head's own files, which may write the running session's wait times into the
    # description instead of only the timings comment, so a preview leaves them out.
    def for_preview(timeline, preview)
      current = timeline['agent_time_current']
      return timeline unless preview && current.is_a?(Hash)

      timeline.merge('agent_time_current' => current.except(*AgentTime::INTERVALS))
    end

    # Read since the task started. Without a start, or when markers for more than one host are set,
    # nothing is read so an inherited session is never mistaken for the publisher.
    def current(since, env, pull)
      return unless since

      host = selected_host(env)
      path = transcript(READERS[host], env) if host
      return unless path

      entry = summarize(AgentTimeReader.read(path, since:))
      entry&.merge('id' => id(path, pull), 'host' => host)
    rescue SystemCallError, IOError, EncodingError, TypeError, ArgumentError
      nil
    end

    def selected_host(env)
      active = PublisherAttribution::HOST_VARIABLES.select do |variable|
        variable == 'PI_CODING_AGENT' ? env[variable] == 'true' : !env[variable].to_s.empty?
      end
      HOSTS[active.first] if active.one?
    end

    # The id tells sessions apart within one pull request; mixing in the pull request keeps two pull
    # requests from one chat from sharing an id that would link them.
    def id(path, pull) = Digest::SHA256.hexdigest([pull['url'], pull['number'], path].join("\0"))[0, 16]

    def transcript(reader, env)
      return reader.session_file(env) if reader == AntigravityTranscript

      variable = reader == ClaudeUsage ? 'CLAUDE_CODE_SESSION_ID' : 'CODEX_THREAD_ID'
      reader.session_file(env[variable], environment: env)
    end

    def summarize(reader)
      turns = reader.turns
      return if turns.empty?

      waiting, working = reader.calls.partition { |call| call.first == 'waiting' }
      { **busy(turns, spans(waiting), spans(waiting + working)), **waited(reader, between(turns)),
        'tools' => by_category(working) }
    end

    # Each kind of wait on a person keeps its times beside its total. A question still open has no end yet, so
    # only answered ones are listed; the total still counts it up to the last record.
    def waited(reader, gaps)
      answered = reader.finished_calls.select { |call| call.first == 'waiting' }
      { 'between_turns_ms' => ms(length(gaps)), 'waits' => AgentTime.intervals(covered(answered)),
        'between_turns' => AgentTime.intervals(gaps) }
    end

    # Time in turns, less questions to a person; model time is what is left when no call of any kind ran.
    def busy(turns, waiting, any_call)
      total = turns.sum { |turn| turn.to - turn.from }
      { 'active_ms' => ms(total - waiting), 'model_ms' => ms([total - any_call, 0].max), 'waiting_ms' => ms(waiting) }
    end

    # Milliseconds per tool category, in the fixed category order.
    def by_category(calls)
      totals = calls.group_by(&:first).transform_values { |group| ms(spans(group)) }
      AgentTime::CATEGORIES.filter_map { |category| [category, totals[category]] if totals[category]&.positive? }.to_h
    end

    # Seconds covered by any of the calls, so parallel calls are not counted twice.
    def spans(calls) = length(covered(calls))

    # The calls' times with overlaps joined, in order.
    def covered(calls) = merge(calls.map { |call| call[1..] }.sort)

    def length(intervals) = intervals.sum { |from, to| to - from }

    def merge(intervals)
      intervals.each_with_object([]) do |(from, to), merged|
        last = merged.last
        last && from <= last[1] ? last[1] = [last[1], to].max : merged << [from, to]
      end
    end

    # Only a gap that ends with a person's message waits on that person; a background wake does not.
    def between(turns)
      turns.each_cons(2).filter_map do |previous, following|
        [previous.to, following.from] if following.prompted && following.from > previous.to
      end
    end

    def ms(seconds) = (seconds * 1000).round
  end
end
