# frozen_string_literal: true

require 'time'
require_relative '../error'
require_relative 'agent_time'
require_relative 'measured_steps'
require_relative 'run_summary'
require_relative 'timeline_steps'
require_relative 'timing_bars'
require_relative 'timing_stretches'
require_relative 'task_timing'
require_relative 'time_zone'

module Shaka
  # Renders the time between checkpoints, how long each checkpoint waited on a person, and the
  # measured steps, such as validation runs, that the pull request's sessions recorded.
  class TimingsDetails
    SUMMARY = 'Timings'
    UNAVAILABLE = 'GitHub did not supply the timeline; the next update tries again.'
    OPEN = ['still waiting', 'this update'].freeze
    GUIDE = '[Understand the timings](https://shaka.shakacode.com/docs/reference/timings).'
    LEGEND = 'Times are %s wall-clock time. A wait runs from when an attention label goes on until it ' \
             'comes off or the pull request merges or closes.'
    MAX_ROWS = MeasuredSteps::MAX_ROWS
    LINK = 'timings_comment'
    FOLD = '<details><summary>Timeline, stretches and steps</summary>'
    READ_ALL = 'Read every timing in [the timings comment](%s).'

    # Only the helper's timeline names the timings comment, so supplied content cannot add or keep the link,
    # even when an older installed helper renders through these files.
    def self.linked(content, timeline)
      url = timeline.is_a?(Hash) ? timeline[LINK] : nil
      url ? content.merge(LINK => url) : content.except(LINK)
    end

    def self.refuse_free_form!(items)
      return unless items.any? { |item| item.is_a?(Hash) && item['summary'].to_s.strip.match?(/\Atimings\b/i) }

      raise Error, 'Publication timings are read from the pull request timeline, not supplied as a details item.'
    end

    # With a timings comment, the description keeps only the link; the comment shows the rest.
    def self.for(timeline, time_zone = nil, comment: nil)
      timeline ? [new(timeline, time_zone:).detail(comment)] : []
    end

    # The timings comment's text: the section's summary as its heading, then what the description used to fold. With
    # no time split, such as when GitHub supplied no timeline, there is no comment and the description keeps it all.
    def self.comment(timeline, time_zone = nil)
      return unless timeline

      details = new(timeline, time_zone:)
      details.time_line or return
      ["## #{details.summary}", *details.charts, FOLD, *details.visible_parts, '</details>', *details.hidden_parts]
        .join("\n\n")
    end

    # The helper sets rendered_at so the description and its timings comment count up to the same moment.
    def initialize(timeline, now: nil, time_zone: nil)
      @timeline = timeline
      @now = (now || (timeline['rendered_at'] if timeline.is_a?(Hash)) || Time.now).utc
      @zone = TimeZone.renderable(time_zone)
    end

    def detail(comment = nil)
      parts = comment ? [format(READ_ALL, comment)] : [*visible_parts, *hidden_parts(waits: false)]
      { 'summary' => comment ? "#{SUMMARY} · in the timings comment" : summary, 'body' => parts.compact.join("\n\n") }
    end

    def visible_parts = visible(Array(@timeline['steps']), @timeline.fetch('dropped_steps', 0))

    # The hidden lines let the next update, from any session, keep these timings. They travel with the full
    # timings: in the timings comment, or in the description while it keeps every timing. Only the comment, with
    # its own size budget, keeps when each wait on a person started and ended.
    def hidden_parts(waits: true)
      steps = Array(@timeline['steps'])
      sessions = Array(@timeline['agent_time']).map { |entry| waits ? entry : entry.except(*AgentTime::INTERVALS) }
      [TimelineSteps.hidden(steps, @timeline.fetch('dropped_steps', 0)), TaskTiming.hidden(@timeline),
       AgentTime.hidden(sessions)].compact
    end

    def summary = "#{SUMMARY} · #{timeline_gap ? 'timeline unavailable' : totals(timing_rows)}"

    # One line saying what the task waited on, or nil when GitHub supplied no timeline.
    def time_line(link = nil)
      return if timeline_gap || timing_rows.empty?

      TimeSplit.line(split_rows, @timeline, link)
    end

    # The comment's charts: where the time went, then one row per round of checks. Any failure to draw them leaves
    # the folded timeline and tables, which the comment always carries.
    def charts
      [TimeSplit.where(split_rows, @timeline), Rounds.table(Array(@timeline['steps']), @zone)].compact
    rescue StandardError
      []
    end

    private

    def visible(steps, dropped)
      # The reason can quote gh output, so it stays out of the public body.
      unavailable = timeline_gap
      chart = bars(steps, unavailable)
      [*(unavailable ? [unavailable, chart] : stretches(chart)), TaskTiming.summary(@timeline, @zone),
       *MeasuredSteps.new(@zone).parts(steps, dropped, charted: !chart.nil?),
       AgentTime.summary(Array(@timeline['agent_time'])), (GUIDE unless unavailable)]
    end

    def timeline_gap
      return UNAVAILABLE if @timeline.key?('unavailable')

      'GitHub did not supply the merge time.' if @timeline['merged_pr'] && !@timeline['merged']
    end

    def timing_rows = @timing_rows ||= TimingStretches.new(@timeline, @now).rows

    # The split ends at this render: a label GitHub dated later than this machine's clock adds no time.
    def split_rows = timing_rows.filter_map { |row| (to = [row[:to], @now].min) > row[:from] && row.merge(to:) }

    def stretches(chart)
      rows = timing_rows
      ["**Totals:** #{totals(rows)}", chart, table(rows.last(MAX_ROWS)), omitted(rows), format(LEGEND, @zone)]
    end

    # The bars are a convenience, so any failure to draw them leaves the full tables in place.
    def bars(steps, unavailable)
      draw_bars(unavailable ? [] : timing_rows, steps)
    rescue StandardError
      nil
    end

    def draw_bars(rows, steps) = TimingBars.new(rows, steps, @zone).render

    def totals(rows)
      waited = rows.select { |row| row[:wait] }
      parts = ["#{duration(total(rows.reject { |row| row[:wait] }))} between checkpoints"]
      parts << "#{duration(total(waited))} waiting on a person in #{count(waited.size)}" unless waited.empty?
      parts.join(' · ')
    end

    def omitted(rows)
      return if rows.size <= MAX_ROWS

      "Showing the latest #{MAX_ROWS} of #{rows.size} stretches; the totals include all of them."
    end

    def count(waits) = waits == 1 ? '1 wait' : "#{waits} waits"
    def total(rows) = rows.sum { |row| row[:to] - row[:from] }

    def table(rows)
      lines = ['| Stretch | From | To | Time |', '| --- | --- | --- | ---: |']
      lines.concat(rows.map { |row| "| #{[row[:name], clock(row[:from]), to_cell(row), length(row)].join(' | ')} |" })
      lines.join("\n")
    end

    def to_cell(row) = row[:ending] ? "#{clock(row[:to])} (#{row[:ending]})" : clock(row[:to])
    # A stretch still running when this update rendered keeps growing until the next one.
    def length(row) = "#{duration(row[:to] - row[:from])}#{' so far' if OPEN.include?(row[:ending])}"
    def clock(time) = TimeZone.strftime(time, @zone, '%Y-%m-%d %H:%M')

    def duration(seconds) = RunSummary.elapsed(seconds)

    # Splits a pull request's time by what it waited on: local checks, a person, or the agent itself. The
    # split adds the sessions' waits on a person's answers as totals, without placing them in time, so that share
    # is marked as an estimate.
    module TimeSplit
      module_function

      SQUARES = 20
      COLORS = { 'Local checks' => '🟦', 'Waiting on a person' => '🟨', 'Agent' => '🟩' }.freeze

      def window(rows)
        from = rows.map { it[:from] }.min
        [from, rows.map { it[:to] }.max - from]
      end

      # The comment's split: a bar of colored squares, then each part's time, share and what it is made of.
      def where(rows, timeline)
        from, total = window(rows)
        return unless total.positive?

        parts = parts(rows, timeline, from, total)
        table = parts.map do |name, sec, about|
          "| #{COLORS[name]} #{name} | #{about}#{RunSummary.elapsed(sec)} | #{share(sec, total)} | " \
            "#{made_of(name, rows, timeline, from, total)} |"
        end
        ["### Where the time went · #{RunSummary.elapsed(total)}", squares(parts, total),
         ['| Waiting on | Time | Share | Made of |', '| --- | ---: | ---: | --- |', *table].join("\n")]
      end

      # Each part gets its rounded share of the squares; leftovers go to the parts rounded down the most.
      def squares(parts, total)
        counts = counts(parts.map { |_, sec, _| sec.fdiv(total) * SQUARES })
        parts.zip(counts).map { |(name, _, _), count| COLORS[name] * count }.join
      end

      def counts(cells)
        cells = cells.map { [it, 0].max }
        whole = cells.map(&:floor)
        cells.each_index.sort_by { whole[it] - cells[it] }.first(SQUARES - whole.sum).each { whole[it] += 1 }
        whole
      end

      def made_of(name, rows, timeline, from, total)
        case name
        when 'Local checks' then checks_made_of(spans_by_kind(Array(timeline['steps']), from, from + total))
        when 'Waiting on a person' then person_made_of(rows, timeline, from, total)
        else 'thinking, editing, git and GitHub'
        end
      end

      def checks_made_of(kinds)
        { 'evidence run' => 'validation', 'review run' => 'review', 'post-implementation run' => 'checkpoint' }
          .filter_map { |kind, noun| (n = kinds[kind]) && "#{n} #{noun} #{n == 1 ? 'run' : 'runs'}" }
          .join(', ').then { it.empty? ? 'none recorded' : it }
      end

      # Labelled waits count only where no check ran, as the split counts them.
      def person_made_of(rows, timeline, from, total)
        labelled = labelled(rows, spans(Array(timeline['steps']), from, from + total))
        asked = asked(timeline)
        parts = []
        parts << "#{RunSummary.elapsed(labelled)} labelled waits" if labelled.positive?
        parts << "~#{RunSummary.elapsed(asked)} answering the agent in chat, reported as a total" if asked.positive?
        parts.empty? ? 'none recorded' : parts.join(', ')
      end

      def labelled(rows, checks) = covered(checks + waits(rows)) - covered(checks)

      def spans_by_kind(steps, from, to)
        steps.select { spans([it], from, to).any? }.group_by { it['command'] }.transform_values(&:size)
      end

      def share(seconds, total) = seconds / total < 0.005 ? '<1%' : "#{(seconds / total * 100).round}%"

      def line(rows, timeline, link)
        from, total = window(rows)
        return unless total.positive?

        parts = parts(rows, timeline, from, total).map { |name, sec, about| part(name, sec, about, total, link) }
        # Short sentences, so a repository's prose limits never refuse this generated line. The linked description
        # gives only the shares; the comment adds each duration.
        ["**Time:** #{RunSummary.elapsed(total)}.", *parts, ("[Timings](#{link})" if link)].compact.join(' ')
      end

      # A check that runs while a label marks a wait counts as checks, as the timeline chart draws it.
      def parts(rows, timeline, from, total)
        steps = spans(Array(timeline['steps']), from, from + total)
        checks = covered(steps)
        asked = asked(timeline)
        person = [covered(steps + waits(rows)) - checks + asked, total - checks].min
        [['Local checks', checks, ''], ['Waiting on a person', person, asked.positive? ? '~' : ''],
         ['Agent', total - checks - person, '~']]
      end

      # Waits a label marked, such as for an answer or merge approval.
      # A label GitHub dated after this machine rendered gives a reversed wait, which covers no time.
      def waits(rows) = rows.select { it[:wait] && it[:to] > it[:from] }.map { [it[:from], it[:to]] }

      # The agent sessions' waits for a person in chat, on questions and between turns, added as totals.
      def asked(timeline)
        Array(timeline['agent_time']).sum { it['waiting_ms'].to_i + it['between_turns_ms'].to_i } / 1000.0
      end

      def part(name, seconds, about, total, brief)
        share = share(seconds, total)
        return "#{name} #{about unless share.start_with?('<')}#{share}." if brief

        # The estimate marker goes on the duration, or on the share when the duration reads <1m.
        elapsed = RunSummary.elapsed(seconds)
        return "#{name} #{about}#{elapsed} (#{share})." unless elapsed.start_with?('<')

        "#{name} #{elapsed} (#{about unless share.start_with?('<')}#{share})."
      end

      # Validation, local review and checkpoint runs inside the pull request's time.
      def spans(steps, from, to)
        steps.filter_map do |step|
          start = Time.iso8601(step['at'].to_s)
          span = [[start, from].max, [start + (step['duration_ms'].to_i / 1000.0), to].min]
          span if span.last > span.first
        rescue ArgumentError
          nil
        end
      end

      # Time any span covers, counting overlaps once.
      def covered(spans)
        merged = spans.sort.each_with_object([]) do |(a, b), out|
          out.any? && a <= out.last[1] ? out.last[1] = [out.last[1], b].max : out << [a, b]
        end
        merged.sum { |a, b| b - a }
      end
    end

    # One row per round of checks. A round's validation runs come first; the next validation after a review starts
    # a new round, and a checkpoint closes one.
    module Rounds
      module_function

      ORDER = ['evidence run', 'review run', 'post-implementation run'].freeze
      HEADER = ['| Round | Started | Since last round | Validation | Review | Checkpoint |',
                '| --- | --- | ---: | --- | --- | --- |'].freeze
      NOTE = 'Since last round is the wall-clock time from the end of the previous round, ' \
             'such as the agent fixing what it found or a wait on a person.'

      def table(steps, zone)
        rounds = group(runs(steps))
        return if rounds.empty?

        shown = lines(rounds, nil, zone).last(MAX_ROWS)
        ["### Rounds · #{rounds.size}", [*HEADER, *shown].join("\n"), omitted(rounds.size, shown.size), NOTE].compact
      end

      def lines(rounds, previous, zone)
        rounds.each_with_index.map do |round, i|
          start = round.first[:from]
          row = cells(i + 1, round, TimeZone.strftime(start, zone, '%m-%d %H:%M'), since(previous, start))
          previous = round.map { it[:to] }.max
          row
        end
      end

      def runs(steps)
        runs = steps.filter_map do |step|
          from = Time.iso8601(step['at'].to_s)
          { kind: step['command'], from:, to: from + (step['duration_ms'].to_i / 1000.0), ok: step['exit'].to_i.zero? }
        rescue ArgumentError
          nil
        end
        # The log keeps whole seconds, so runs that start together sort in the order a round runs them.
        runs.sort_by { [it[:from], rank(it)] }
      end

      def rank(run) = ORDER.index(run[:kind]) || ORDER.size

      def group(runs)
        runs.each_with_object([]) do |run, rounds|
          last = rounds.last
          rounds << [] if last.nil? || closed?(last, run)
          rounds.last << run
        end
      end

      # Only a checkpoint that finished closes its round; a failed attempt stays in the round it retries.
      def closed?(round, run)
        kinds = round.map { it[:kind] }
        round.any? { it[:kind] == 'post-implementation run' && it[:ok] } ||
          (run[:kind] == 'evidence run' && kinds.include?('review run'))
      end

      def cells(number, round, started, since)
        kinds = round.group_by { it[:kind] }
        validation = Array(kinds['evidence run']).map { "#{length(it)} #{it[:ok] ? '✓' : '✗'}" }.join(', ')
        "| #{number} | #{started} | #{since} | #{validation.empty? ? '—' : validation} | " \
          "#{checks(kinds['review run'])} | #{checks(kinds['post-implementation run'])} |"
      end

      # Reviewers run side by side, so a round's review time counts their overlap once.
      def checks(runs)
        return '—' unless runs

        time = RunSummary.elapsed(TimeSplit.covered(runs.map { [it[:from], it[:to]] }))
        failed = runs.count { !it[:ok] }
        failed.zero? ? time : "#{time}, #{failed} ✗"
      end

      def since(from, to) = from && to > from ? RunSummary.elapsed(to - from) : '—'

      def length(run) = RunSummary.elapsed(run[:to] - run[:from])

      def omitted(all, shown)
        "Showing the latest #{shown} of #{all} rounds." if all > shown
      end
    end
  end
end
