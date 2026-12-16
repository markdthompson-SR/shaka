# frozen_string_literal: true

require 'digest'
require 'json'
require 'time'
require_relative '../call_log'
require_relative 'usage_details'
require_relative '../doctor/machine_alias'
require_relative 'failed_tests'
require_relative 'phases'
require_relative 'managed_region'
require_relative 'provenance'

module Shaka
  # Collects a pull request's measured steps: the validation, local review, and product
  # checkpoint runs this machine's call log tagged with one of its commits, plus the steps an
  # earlier update carried from any session or machine. A step whose record is
  # unreadable is left out, so neither source can block publication.
  module TimelineSteps
    NAMES = { 'evidence run' => 'Validation', 'review run' => 'Local review',
              'post-implementation run' => 'Product checkpoint' }.freeze
    # Validation runs that time the candidate; setup and the hosted CI trigger do not.
    CHECKS = %w[validate validate_local test].freeze
    HIDDEN = /^<!-- timeline-steps (\{.*\}) -->$/
    # The newest steps are kept, so the carried line stays a small part of GitHub's body limit.
    MAX_STEPS = 50
    ID = /\A[0-9a-f]{16}\z/
    COMMIT = /\A[0-9a-f]{12}\z/

    module_function

    # Adds the steps to the timeline the timings section renders, with how many older ones are no
    # longer kept. A fork's author can edit its body, so steps carried there are not republished;
    # this machine's own log still counts.
    def attach(timeline, github, pull, env: ENV)
      fresh = logged(CallLog.path(env), github.repository, Array(timeline['commits']),
                     Doctor::MachineAlias.publishable(env))
      carried, dropped = same_repository?(pull) ? from_text(CarriedTimings.texts(pull)) : [[], 0]
      kept, dropped = retain(merge(carried, unseen(fresh, carried, dropped)), dropped)
      timeline.merge('steps' => kept, 'dropped_steps' => dropped)
    end

    def retain(steps, dropped)
      kept = steps.last(MAX_STEPS)
      [kept, dropped + steps.size - kept.size]
    end

    # A logged step no newer than the oldest kept one, and not kept itself, was already counted as
    # dropped, so it is not counted again. Times have whole seconds, so steps can share the boundary.
    def unseen(fresh, carried, dropped)
      return fresh unless dropped.positive? && carried.any?

      oldest = carried.first['at']
      kept = carried.to_set { |step| step['id'] }
      fresh.reject { |step| step['at'] <= oldest && !kept.include?(step['id']) }
    end

    def same_repository?(pull)
      head, base = %w[head base].map { |side| pull.dig(side, 'repo', 'full_name') }
      head.is_a?(String) && head == base
    end

    # Steps are sorted by start time, and a step both carried and logged again appears once.
    # The id breaks ties, so the same steps are cut at the limit on every update.
    def merge(*lists) = lists.flatten.uniq { |step| step['id'] }.sort_by { |step| step.values_at('at', 'id') }

    # The dropped count travels with the steps, so a later reader knows the history is partial.
    def hidden(steps, dropped = 0) = "<!-- timeline-steps #{JSON.generate('steps' => steps, 'dropped' => dropped)} -->"

    def read(body) = from_text(CarriedTimings.description(body))

    def from_text(texts) = CarriedTimings.steps(CarriedTimings.first_lines(texts, HIDDEN).filter_map { parse(it) })

    def logged(path, repository, commits, machine)
      return [] if path.nil? || commits.empty?

      records = run_lines(path).filter_map { |line| parse(line) }
      records.select(&owned_by(repository, commits)).filter_map { |record| step(record, machine) }
    rescue SystemCallError, IOError
      []
    end

    # Every step command ends in `run`, so the log's other lines, the great majority, are not parsed.
    def run_lines(path) = File.foreach(path, encoding: 'UTF-8').select { |line| line.include?(' run"') }

    def owned_by(repository, commits)
      heads, trees = %w[oid tree].map { |key| commits.map { |commit| commit[key] } }
      ->(record) { ours?(record, repository, heads, trees) }
    end

    def parse(line)
      record = JSON.parse(line)
      record if record.is_a?(Hash)
    rescue JSON::ParserError, EncodingError
      nil
    end

    # A review or checkpoint names the head it judged; a validation run names the tree it tested,
    # which is a commit's tree once that work is committed.
    def ours?(record, repository, heads, trees)
      return false unless [nil, repository].include?(record['repository'])

      return CHECKS.include?(record['check']) && trees.include?(record['tree']) if record['command'] == 'evidence run'

      NAMES.key?(record['command']) && heads.include?(record['head'])
    end

    def step(record, machine)
      identity = record.values_at('at', 'command', 'check', 'head', 'tree', 'provider', 'duration_ms')
      checked(record.slice('command', 'check', 'at', 'duration_ms', 'awake_ms', 'exit', 'provider', 'model', 'effort',
                           'phases', 'failed_tests')
                    .merge('id' => Digest::SHA256.hexdigest(JSON.generate(identity))[0, 16], 'machine' => machine,
                           'commit' => (record['head'][0, 12] unless record['command'] == 'evidence run')))
    end

    # Carried steps come from editable text, so every field is checked again before it renders.
    # A string some JSON versions decode with an invalid encoding makes a pattern raise; that row is dropped.
    def checked(step)
      return unless step.is_a?(Hash) && valid_identity?(step) && valid_timing?(step)

      at = Time.iso8601(step['at']).utc.iso8601
      step.slice('id', 'command', 'check', 'duration_ms', 'exit')
          .merge('at' => at, **tags(step), 'machine' => machine(step['machine']), **measured(step)).compact
    rescue ArgumentError, EncodingError
      nil
    end

    # The awake time and a validation command's own phases and failing test classes, when recorded; the
    # session never leaves the log.
    def measured(step)
      awake = step['awake_ms']
      validation = step['command'] == 'evidence run'
      phases = validation ? Phases.sanitize(step['phases']) : []
      failed = validation ? FailedTests.sanitize(step['failed_tests']) : []
      { 'awake_ms' => (awake if awake.is_a?(Integer) && awake.between?(0, step['duration_ms'])),
        'phases' => (phases unless phases.empty?), 'failed_tests' => (failed unless failed.empty?) }
    end

    def tags(step) = %w[provider model effort].to_h { |key| [key, CallLog.shaped(key, step[key])] }.merge(judged(step))

    # A review or checkpoint keeps the commit it judged, abbreviated; a validation run has a check and matches by tree.
    def judged(step) = step['check'] ? {} : { 'commit' => commit(step['commit']) }

    # A carried value can be any JSON, including a string with an invalid encoding, so only a matchable string is tried.
    def commit(value) = (value if CallLog.matchable?(value) && COMMIT.match?(value))

    def machine(value) = (value if value.is_a?(String) && ExecutionProvenance::SAFE_VALUE.match?(value))

    def valid_identity?(step)
      CallLog.matchable?(step['id']) && ID.match?(step['id']) && NAMES.key?(step['command']) &&
        (step['command'] == 'evidence run' ? CHECKS.include?(step['check']) : step['check'].nil?)
    end

    def valid_timing?(step)
      Time.iso8601(step['at'].to_s) && step['duration_ms'].is_a?(Integer) && !step['duration_ms'].negative? &&
        step['exit'].is_a?(Integer)
    rescue ArgumentError
      false
    end
  end

  # Every place an earlier update left the hidden timing lines, read together: this account's timings comment, and
  # the description, which keeps them while the comment cannot be updated and on pull requests published before they
  # moved. The comment is the helper's own, so all of it is read.
  module CarriedTimings
    module_function

    # The timings comment, when the description command listed it and it carries the hidden timing lines.
    def comment(pull)
      body = pull['shaka_timings_comment'].to_s.gsub("\r\n", "\n")
      body if body.match?(TimelineSteps::HIDDEN)
    end

    def texts(pull) = [comment(pull), description(pull['body'])].compact

    # In the description only the generated Timings section counts, so a record quoted elsewhere is not read.
    def description(body)
      region = Publishing.managed_region(body).to_s
      metrics = UsageEstimate.metrics(region)
      metrics ? timings_section(metrics) : region
    end

    def timings_section(metrics)
      summary = %r{^<summary>Timings · [^\r\n]+</summary>\r?\n}
      generated = metrics.scan(%r{#{summary}\r?\n(?=<!-- shaka:stats )(.*?)^</details>}m)
      sections = generated.empty? ? metrics.scan(%r{#{summary}(.*?)^</details>}m) : generated
      sections.one? ? sections.first.first : ''
    end

    # Each text's first line is its record; an example quoted later in it is not.
    def first_lines(texts, pattern) = Array(texts).filter_map { |text| text[pattern, 1] }

    # Each line adds its steps. A line dropped only steps older than its oldest kept one, so steps another line keeps
    # are not counted as dropped again.
    def steps(found)
      kept = found.map { |data| [checked(data['steps']), data['dropped']] }
      steps = TimelineSteps.merge(kept.flat_map(&:first))
      [steps, kept.map { |list, count| dropped(list, count, steps) }.max || 0]
    end

    def checked(steps) = Array(steps).filter_map { |step| TimelineSteps.checked(step) }

    # How many of a line's dropped steps no line keeps: it dropped only steps that sort before its oldest kept one,
    # in the start time and id order retention cuts by.
    def dropped(kept, dropped, steps)
      return 0 unless dropped.is_a?(Integer) && dropped.positive?

      oldest = kept.map { it.values_at('at', 'id') }.min
      oldest ? [dropped - steps.count { (it.values_at('at', 'id') <=> oldest).negative? }, 0].max : dropped
    end
  end
end
