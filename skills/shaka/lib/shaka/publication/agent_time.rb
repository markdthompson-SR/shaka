# frozen_string_literal: true

require 'json'
require 'time'
require_relative 'managed_region'
require_relative 'run_summary'
require_relative 'timeline_steps'

module Shaka
  # Where the agent's own time went in each chat session that updated this description: model time,
  # each kind of tool call, and time spent waiting on a person. Each session's latest totals are kept
  # in a hidden line, so an update from another session or machine adds to them. Only totals by fixed
  # category and the start and end of recent waits on a person are published; the session is named by a
  # hash, and no command or prompt text is kept. The running session's totals arrive in the timeline
  # from AgentTimeSession, so this module reads no transcript.
  module AgentTime
    HIDDEN = /^<!-- agent-time (\{.*\}) -->$/
    CATEGORIES = %w[validation review helper git_github shell files browser_mcp subagents other_tools].freeze
    LABELS = { 'model' => 'model', 'validation' => 'validation', 'review' => 'review', 'helper' => 'Shaka helper',
               'git_github' => 'git/GitHub', 'shell' => 'other shell', 'files' => 'files',
               'browser_mcp' => 'browser/MCP', 'subagents' => 'subagents', 'other_tools' => 'other tools' }.freeze
    HOSTS = ['Claude Code', 'Codex', 'Antigravity'].freeze
    MAX_SESSIONS = 10
    ID = /\A[0-9a-f]{16}\z/
    COUNTS = %w[active_ms model_ms waiting_ms between_turns_ms].freeze
    # Start and end of each question to a person and each wait for their next message, in whole seconds. A session
    # written before these were kept, by an older helper, or in a description without the timings comment lacks the
    # keys, so its times are unknown; an empty list means none was recorded.
    INTERVALS = %w[waits between_turns].freeze
    # About 48 characters each; the newest are kept.
    MAX_INTERVALS = 20
    STAMP = /\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ\z/

    module_function

    def attach(timeline, pull)
      return timeline unless timeline && pull

      carried = TimelineSteps.same_repository?(pull) ? from_text(CarriedTimings.texts(pull)) : []
      fresh = timeline['agent_time_current']
      sessions = (carried.reject { |entry| entry['id'] == fresh&.fetch('id') } + [fresh].compact)
      timeline.except('agent_time_current').merge('agent_time' => sessions.last(MAX_SESSIONS))
    end

    def read(body) = from_text(CarriedTimings.description(body))

    # A session's totals only grow, so where two lines name one session its larger totals are the later ones. The
    # later line lists the sessions in the order they last updated, so a session keeps its place there.
    def from_text(texts)
      found = CarriedTimings.first_lines(texts, HIDDEN).flat_map { |line| sessions(line) }
      latest = largest(found)
      found.reverse.uniq { |entry| entry['id'] }.reverse.map { |entry| with_waits(latest[entry['id']], found) }
           .last(MAX_SESSIONS)
    end

    # A copy written without wait times, such as a description's while the timings comment could not be edited,
    # takes them from the largest other copy of the session that has them, so they are never lost to it.
    def with_waits(entry, found)
      INTERVALS.reject { |key| entry.key?(key) }.reduce(entry) do |kept, key|
        donor = found.select { |copy| copy['id'] == entry['id'] && copy.key?(key) }.max_by { |copy| total(copy) }
        donor ? kept.merge(key => donor[key]) : kept
      end
    end

    # Every total, tool times included, only grows; on a tie the later line wins.
    def largest(found)
      found.each_with_index.group_by { |entry, _| entry['id'] }.transform_values do |entries|
        entries.max_by { |entry, index| [total(entry), index] }.first
      end
    end

    def total(entry) = entry.values_at(*COUNTS).sum + entry['tools'].values.sum

    def sessions(line)
      data = JSON.parse(line)
      data.is_a?(Hash) ? Array(data['sessions']).filter_map { |entry| checked(entry) } : []
    rescue JSON::ParserError
      []
    end

    # Carried sessions come from editable text, so every field is checked before it renders.
    def checked(entry)
      return unless identified?(entry)

      counts = entry.slice(*COUNTS)
      tools = entry['tools'].is_a?(Hash) ? entry['tools'].slice(*CATEGORIES) : {}
      return unless counts.size == COUNTS.size && [*counts.values, *tools.values].all? { |value| count?(value) }

      entry.slice('id', 'host').merge(counts, 'tools' => tools, **carried_intervals(entry))
    end

    # A malformed list is left out rather than dropping the session, so its totals still render.
    def carried_intervals(entry)
      INTERVALS.filter_map do |key|
        list = entry[key]
        valid = list.select { |pair| interval?(pair) } if list.is_a?(Array)
        # An empty list means none was recorded, so a list whose every pair was malformed is left out instead.
        [key, valid.sort.last(MAX_INTERVALS)] if valid && (valid.any? || list.empty?)
      end.to_h
    end

    def interval?(pair)
      pair.is_a?(Array) && pair.size == 2 && pair.all? { |stamp| stamp?(stamp) } && pair.first < pair.last
    end

    # Fixed width keeps each interval small; the round trip refuses a date such as February 30.
    def stamp?(value)
      value.is_a?(String) && STAMP.match?(value) && Time.iso8601(value).utc.iso8601 == value
    rescue ArgumentError
      false
    end

    # Whole-second UTC times for the newest intervals, in order. One that starts and ends in the same second is
    # left out; its time still counts in the total.
    def intervals(times)
      times.map { |pair| pair.map { |time| time.getutc.iso8601 } }.select { |from, to| from < to }.sort
           .last(MAX_INTERVALS)
    end

    # An id with an invalid encoding, as some JSON versions decode an unpaired surrogate, is dropped, not matched.
    def identified?(entry)
      entry.is_a?(Hash) && CallLog.matchable?(entry['id']) && ID.match?(entry['id']) && HOSTS.include?(entry['host'])
    end

    # A total over a year is not a measurement; dropping it keeps the renderer's arithmetic finite.
    def count?(value) = value.is_a?(Integer) && value.between?(0, 365 * 24 * 3_600_000)

    def hidden(sessions)
      "<!-- agent-time #{JSON.generate('sessions' => sessions)} -->" if sessions.any?
    end

    # "**Agent time:** 2h 10m working in 2 sessions: model 1h 20m · validation 25m · …"
    def summary(sessions)
      return if sessions.empty?

      total = ->(key) { duration(sessions.sum { |entry| entry[key] }) }
      count = sessions.size == 1 ? '1 session' : "#{sessions.size} sessions"
      "**Agent time:** #{total.call('active_ms')} working in #{count}: #{breakdown(sessions)}. " \
        "Waiting on a person: #{total.call('waiting_ms')} on questions, " \
        "#{total.call('between_turns_ms')} between turns."
    end

    # Model time and each tool category of at least a second, largest first.
    def breakdown(sessions)
      kept = totals(sessions).select { |_name, value| value >= 1000 }.sort_by { |_name, value| -value }
      kept.map { |name, value| "#{LABELS.fetch(name)} #{duration(value)}" }.join(' · ')
    end

    def totals(sessions)
      tools = CATEGORIES.to_h { |category| [category, sessions.sum { |entry| entry['tools'].fetch(category, 0) }] }
      { 'model' => sessions.sum { |entry| entry['model_ms'] }, **tools }
    end

    def duration(milliseconds) = RunSummary.duration(milliseconds)
  end
end
