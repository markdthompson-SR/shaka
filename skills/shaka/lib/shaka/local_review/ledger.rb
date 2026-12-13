# frozen_string_literal: true

require 'json'
require_relative '../error'
require_relative 'bundle'
require_relative 'evidence'
require_relative 'finding'
require_relative 'ledger_batch'
require_relative 'ledger_running'
require_relative 'budget'
require_relative 'timing'
require_relative 'triage_history'
require_relative '../repository_config/review_schema'

module Shaka
  # Compact terminal attempts stay beside the ledger without rewriting protected history.
  module LocalReviewAttemptHistory
    # Keep attribution and terminal state, never prompt, report, diagnostic or error prose.
    ATTEMPT_FIELDS = %w[head reviewer status attempted failure_stage failure_cause started_at
                        duration_ms timeout_seconds requested_model requested_effort model prompt_source
                        criteria_ref coverage ledger_id reviewer_started].freeze

    def attempt_log = "#{path}.attempts.jsonl"

    # Borrow the ID append will use, without changing a legacy comment's key on a
    # failed launch. Missing reports must not prevent a new reviewer from running.
    def report_id(content = data)
      return content['id'] if content['id']

      rounds = content['rounds']
      first = rounds.first if rounds.is_a?(Array)
      report = first['report'] if first.is_a?(Hash)
      LocalReviewBundle.ledger_id(rounds) if report.is_a?(String) && File.file?(report)
    rescue SystemCallError, ArgumentError
      nil
    end

    # Count only failed launches. Completed rounds are already counted from the ledger,
    # including rounds written before the attempt log carried a ledger ID.
    def observed_failed_starts(content)
      ledger_id = report_id(content)
      return 0 unless ledger_id.is_a?(String) && !ledger_id.empty? && File.file?(attempt_log)

      File.foreach(attempt_log, encoding: 'UTF-8').count { |line| failed_after_launch?(line, ledger_id) }
    rescue SystemCallError
      0
    end

    # Reuse the ledger lock, but do not parse or rewrite its history: even a refused
    # pre-start retry or a corrupt ledger still has a measurable terminal outcome.
    def record_attempt!(result)
      attempt = result.slice(*ATTEMPT_FIELDS)
      # Cleanup can fail after a successful write. That start already counts in rounds.
      attempt.delete('reviewer_started') if @round_saved
      attempt['attempted'] = result['status'] == 'completed' || result.fetch('attempted', false)
      locked do
        File.open(attempt_log, File::WRONLY | File::CREAT | File::APPEND, 0o600) do |file|
          file.write("#{JSON.generate(attempt)}\n")
        end
      end
    end

    private

    def failed_after_launch?(line, ledger_id)
      entry = JSON.parse(line)
      entry.is_a?(Hash) && entry['ledger_id'] == ledger_id && entry['status'] == 'not_completed' &&
        entry['reviewer_started'] == true
    rescue JSON::ParserError
      false
    end
  end

  # Private record of a local review loop: each round's commit, reviewer settings, report, and
  # what became of its findings. It stays outside the checkout until `review publish` renders it,
  # and it has the same shape as that command's content file. Rounds that share a commit form a
  # batch: several reviewers read that commit, and once none is still running, one record triages
  # all their findings together.
  class LocalReviewLedger
    include LocalReviewLedgerBatch
    include LocalReviewLedgerRunning
    include LocalReviewLedgerBudget
    include LocalReviewTriageHistory
    include LocalReviewAttemptHistory

    class RoundCap < Error; end

    attr_reader :path

    # Only `review run` can start a ledger, so only it needs the checkout to keep the ledger out of.
    # The path resolves its directory's links, so every spelling of one ledger, such as `/tmp` and
    # `/private/tmp` on macOS, names the same running marks.
    def initialize(path, root: nil, directory: nil)
      directory = File.realpath(directory || File.dirname(File.expand_path(path)))
      @path = File.join(directory, File.basename(path))
      raise Error, '--ledger must be outside the candidate checkout' if
        root && (directory == root || directory.start_with?("#{root}/"))
    end

    def rounds = data.fetch('rounds')

    def recorded_batch_fixes(source = rounds)
      batch.flat_map do |index|
        LocalReviewFinding.list(source[index]['findings'], "round #{index + 1} finding").select(&:fixed?)
      end.map(&:commit)
    end

    def last_head = rounds.last&.fetch('head')

    # The newest head reviewed before this one: the last batch's commit, or for another reviewer
    # joining the last batch, the batch before it.
    def previous_head(head) = rounds.reverse.find { |round| round['head'] != head }&.fetch('head')

    # A round reviews a new commit on the same base, after the previous batch's findings are
    # recorded, or joins the last batch with a reviewer that has not read that commit. After its
    # settings change, the last commit may start a new batch once its findings are recorded. The
    # cap counts reviewed commits, so neither uses a turn.
    def check_next!(base:, head:, reviewer:, max_rounds: nil)
      check_joins!(base, head, reviewer)
      # Validate ancestry and build the prompt before a cap refusal can change the recorded policy.
      yield if block_given?
      check_cap!(max_rounds) unless head == last_head
      check_batch_recorded! unless rounds.empty? || (head == last_head && !settings_rereview?(head))
    end

    # The newest disposition of every finding so far, keyed by the id rounds share. A commit's
    # rounds are recorded only after all of them finish, so no reviewer sees a sibling's findings.
    def prior_findings
      rounds.each_with_index.with_object({}) do |(round, index), latest|
        LocalReviewFinding.list(round['findings'], "round #{index + 1} finding").each do |finding|
          latest[finding.id] = finding
        end
      end.values
    end

    # The rounds a run's start checks read: every round except those on its own commit.
    def snapshot(head) = rounds.reject { |round| round['head'] == head }

    # Reviewers of one commit run at once, so each append rereads the ledger under a lock. Only
    # other reviewers of the same commit may have landed since `snapshot`; any other change means
    # the start checks read a ledger that no longer exists.
    def append!(base:, round:, snapshot: nil, max_rounds: nil)
      locked { append_round!(base:, round: with_settings(round), snapshot:, max_rounds: self.max_rounds(max_rounds)) }
    end

    # Records what became of every finding on the last commit in one triage, once none of its
    # reviews is still running, and returns the round numbers it recorded. With several
    # reviewers, each finding names the ones that reported it, so a shared finding is one entry.
    def record!(content, head: nil)
      raise Error, 'Record content must be an object.' unless content.is_a?(Hash)

      locked do
        # Reviews still running explain an empty ledger better than the ledger does.
        check_nothing_running!
        select_record_batch!(head)

        record_current!(content)
        prune_running
        batch.map { |index| index + 1 }
      end
    ensure
      @record_head = nil
    end

    private

    def append_round!(base:, round:, snapshot:, max_rounds:)
      check_next!(base:, head: round['head'], reviewer: round['reviewer'], max_rounds:)
      raise Error, 'The ledger changed while this round ran; run the review again.' if
        snapshot && snapshot(round['head']) != snapshot

      kept = round.merge(LocalReviewBundle.store(@path, round.fetch('report')))
      write(with_round_limit(max_rounds).merge('version' => LocalReviewBundle::VERSION, 'base' => base,
                                               'id' => identity, 'rounds' => rounds + [kept]))
      finish_saved_round
    end

    # Names this ledger's PR comment, so two ledgers never share one. A ledger begun before ids
    # existed keeps the first-report key it already published under.
    def identity = data['id'] || LocalReviewBundle.ledger_id(rounds)

    def data
      @data ||= if File.exist?(@path)
                  LocalReviewBundle.ledger!(JSON.parse(File.read(@path, encoding: 'UTF-8')), @path)
                else
                  { 'rounds' => [] }
                end
    end

    def check_joins!(base, head, reviewer)
      return if rounds.empty?
      raise Error, "The ledger's rounds measure the change against #{data['base']}; use a new ledger." unless
        data['base'] == base

      check_new_head!(head, reviewer) unless new_settings_batch?(head)
    end

    def locked
      File.open("#{@path}.lock", File::RDWR | File::CREAT, 0o600) do |lock|
        lock.flock(File::LOCK_EX)
        @data = nil
        yield
      end
    end

    def recorded?(round) = round.key?('findings') || reported_count(round).zero?

    # The count check keeps a finding from dropping out between the report and the comment.
    def check_findings!(round, number)
      findings = LocalReviewFinding.list(round['findings'], "round #{number} finding")
      reported = reported_count(round)
      return if findings.size == reported

      raise Error, "Round #{number}'s report counts #{reported} findings; #{findings.size} were recorded."
    end

    def reported_count(round)
      closing = ReviewAttestation.closing(File.read(round.fetch('report'), encoding: 'UTF-8'))
      raise Error, "Round report #{round['report']} has no FINDINGS count." unless closing

      closing[1].to_i
    end

    def write(content)
      temporary = "#{@path}.#{Process.pid}.tmp"
      File.write(temporary, "#{JSON.pretty_generate(content)}\n", perm: 0o600)
      File.rename(temporary, @path)
      @data = content
    end
  end
end
