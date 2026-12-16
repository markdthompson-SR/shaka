# frozen_string_literal: true

require 'time'
require_relative '../publication/phases'
require_relative '../publication/agent_time'
require_relative '../publication/task_timing'
require_relative '../publication/timeline_steps'
require_relative '../publication/timings_details'
require_relative '../github/timings_comment'

module Shaka
  module TimingsReport
    # One merged pull request's measured time, read from the timings comment its description links and from the
    # helper's own region of that description, which carried the hidden timing lines before they moved to the comment.
    # A pull request from a fork is skipped, because its author can edit those numbers.
    module PullRow
      module_function

      # The linked comment is the one the description's publisher keeps. Only a writer can edit the description, so
      # a comment anyone else posts is never read. Only the link that opens the generated Timings section counts, not a
      # quote of its sentence elsewhere in the description.
      LINKED = Regexp.new("^<summary>#{TimingsDetails::SUMMARY} · in the timings comment</summary>\n" \
                          "(?:(?!</details>)[^\n]*\n)*?" \
                          "#{Regexp.escape(TimingsDetails::READ_ALL).sub('%s', '\S+#issuecomment-(\d+)')}$")

      def call(pull)
        return if pull['isCrossRepository']

        source = source(pull)
        text = CarriedTimings.texts(source)
        steps, dropped = TimelineSteps.from_text(text)
        sessions = AgentTime.from_text(text)
        return if steps.empty? && sessions.empty?

        { **pull.slice('number', 'url'), **span(source, pull), 'failed_validations' => failures(steps),
                                                               'failed_tests' => failed_tests(steps),
                                                               'dropped_steps' => dropped,
                                                               'buckets' => buckets(steps, sessions) }
      end

      # A person who saved the description in GitHub's editor may have left CRLF line endings.
      def source(pull)
        body = pull['body'].to_s.gsub("\r\n", "\n")
        { 'body' => body, 'shaka_timings_comment' => comment(pull, Publishing.managed_region(body)) }
      end

      # When it merged and how long it took from the recorded task start, or from opening without one.
      def span(source, pull)
        merged = Time.iso8601(pull['mergedAt'])
        started = TaskTiming.carried_from(source, merged)['task_started_at'] || Time.iso8601(pull['createdAt'])
        { 'merged_at' => merged.iso8601, 'task_to_merge_ms' => ((merged - started) * 1000).round }
      end

      # Without a link, as after an update that could not list the comment, the pull request author's oldest timings
      # comment stands in. The author can edit the description this report already trusts, so this trusts no one new.
      def comment(pull, region)
        id = region.to_s.scan(LINKED).last&.first
        timings = Array(pull['comments']).grep(Hash).select { it['body'].to_s.start_with?(TimingsComment::TIMINGS_MARK) }
        (id ? linked(timings, id) : authored(timings, pull.dig('author', 'login')))&.fetch('body', nil)
      end

      def linked(timings, id) = timings.find { it['url'].to_s.end_with?("#issuecomment-#{id}") }

      def authored(timings, login)
        timings.select { login && it.dig('author', 'login') == login }.min_by { it['createdAt'].to_s }
      end

      def failures(steps) = steps.count { |step| failed?(step) }

      def failed?(step) = step['command'] == 'evidence run' && !step['exit'].zero?

      # How many failed validation runs named each test class.
      def failed_tests(steps)
        steps.select { |step| failed?(step) }.flat_map { |step| step['failed_tests'] || [] }.tally
      end

      # Milliseconds per named bucket: each kind of step, each validation phase, and each kind of agent time.
      def buckets(steps, sessions)
        totals = Hash.new(0)
        steps.each { |step| step_time(totals, step) }
        phases = Phases.combine(steps.filter_map { |step| step['phases'] })
        phases.each { |name, value| totals["Validation phase: #{name}"] += value }
        sessions.each { |entry| agent_time(totals, entry) }
        totals.reject { |_name, value| value.zero? }
      end

      def step_time(totals, step)
        totals[TimelineSteps::NAMES.fetch(step['command'])] += step['duration_ms']
        totals['Machine asleep during steps'] += step['duration_ms'] - step['awake_ms'] if step['awake_ms']
      end

      def agent_time(totals, entry)
        totals['Agent working'] += entry['active_ms']
        totals['Agent: model'] += entry['model_ms']
        entry['tools'].each { |category, value| totals["Agent: #{AgentTime::LABELS.fetch(category)}"] += value }
        totals['Agent waiting on questions'] += entry['waiting_ms']
      end
    end
  end
end
