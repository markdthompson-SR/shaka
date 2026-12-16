# frozen_string_literal: true

require_relative 'attention'
require_relative 'closing_issues'
require_relative 'error'
require_relative 'merge_queue_commit'
require_relative 'merge_required_checks'
require_relative 'status'
require_relative 'handoff/approval_hold'
require_relative 'handoff/conversation'
require_relative 'handoff/hold'
require_relative 'handoff/merge_wait'
require_relative 'handoff/review_threads'
require_relative 'handoff/squash_note'
require_relative 'handoff/usage'
require_relative 'handoff/walkthrough'
require_relative 'handoff/wip_note'
require_relative 'post_implementation/evidence'
require_relative 'handoff/rendering'

module Shaka
  # Reports what an agent still owes a PR before it ends a turn, and what a resumed session finds.
  # It reads only; the agent settles each owed item and runs it again.
  class Handoff
    include MergeRequiredChecks
    include HandoffRendering
    include HandoffHold
    include HandoffApprovalHold
    include HandoffMergeWait
    include HandoffUsage

    OWED_EXIT = 2
    SHORT = 7
    attr_writer :required_labels, :qa_expected, :required_label_policy, :merge_method_confirmation

    # A Stop hook or script can refuse to end the turn on this status without parsing the report.
    def self.exit_status(result) = result.fetch('owed').empty? ? 0 : OWED_EXIT

    # walkthrough_publish is the repository's walkthrough.publish, which decides whether a missing walkthrough is owed.
    def initialize(github, seam_required_checks: nil, post_implementation: nil, review: nil, walkthrough_publish: nil)
      @github = github
      @walkthrough_publish = walkthrough_publish || RepositoryConfig::WalkthroughSchema.gate(nil)
      @status = Status.new(github, seam_required_checks:, rest_fallback: true)
      @checkpoint = PostImplementationEvidence.new(github, **post_implementation) if post_implementation
      @review = MergeWaitReview.new(github, **review) if review
    end

    # woken_by names what will wake this session, such as a host PR monitor or a background watcher;
    # the PR then needs no attention label, because the agent, not a person, acts next, unless a required
    # check is held for approval.
    def call(head: nil, woken_by: nil)
      @woken_by = wake_source(woken_by)
      pr = @status.call
      live = pr.fetch('headRefOid')
      @owed = []
      @notes = []
      @owed << "PR head moved to #{live}; reread the PR before stopping." if head && head != live
      facts = pr['state'] == 'OPEN' ? open_facts(pr, live) : []
      { 'status' => ["PR ##{@github.number} #{pr['state']} head #{live[0, SHORT]}", *facts].join(' · '),
        'owed' => @owed, 'notes' => @notes, 'head' => live, 'state' => pr['state'] }
        .merge(qa_details(pr), pr.slice('readOver', 'unknownFields'))
    end

    private

    # A blank name, as from an unset variable in a wrapper, would silently excuse a missing label.
    def wake_source(name)
      return if name.nil?
      raise Error, '--woken-by needs a name for what will wake this session.' if name.strip.empty?

      name.strip
    end

    def open_facts(snapshot, live)
      @pull = nil
      read_qa_policy
      checks = snapshot['requiredChecks']
      [attention_fact(snapshot, live), draft_fact(snapshot), description_blockers_fact, hold_fact,
       checks_fact(checks, snapshot['requiredChecksUnavailable']),
       threads_fact, comment_fact(snapshot), walkthrough_fact(live), review_fact(snapshot), checkpoint_fact(live),
       qa_record_fact, *record_facts(snapshot, live)].compact
    end

    # An unsubmitted review by this account outranks every other wait, because only its author can see it.
    # GitHub refuses only a new review beside it, so a merge wait with a current walkthrough just names it.
    def attention_fact(snapshot, live)
      read_labels(snapshot)
      return ready_attention_fact(snapshot) unless walkthrough_reader.pending?
      if readiness_wait? && walkthrough_reader.revision == live
        return note(ready_attention_fact(snapshot), PendingReview::MESSAGE)
      end

      pending_review_fact
    end

    def checks_fact(checks, unavailable)
      return "required checks unavailable: #{unavailable}" if checks.nil?
      return 'no required checks' if checks.empty?

      counts = checks.map { |check| check['bucket'] }.tally.map { |bucket, count| "#{count} #{bucket}" }
      ["required checks #{counts.join(', ')}", held_fact(checks)].compact.join(' · ')
    end

    # Judges each check with the merge gate's own test. An empty set passes, as Ask allows.
    def passing?(checks) = checks.is_a?(Array) && checks.all? { |check| passing_check?(check) }

    # Checked here because this helper's current code runs even for a session that loaded an older Finish.
    # A merge queue takes no message, so the agent passes on what the queue writes instead.
    def squash_fact(snapshot, live)
      return unless merge_requested?
      return unread_method_fact(snapshot, live) if snapshot.fetch('unknownFields', []).include?('isMergeQueueEnabled')

      queue = MergeQueueCommit.for(@github, snapshot)
      return note('merge queue', queue.note) if queue

      squash_message_fact(live)
    end

    def squash_message_fact(live)
      head = SquashNote.new(@github).head
      message = "Publish squash commit message for #{live} in the checkpoint; use `squash-message` for opt-out."
      return owe('no squash message', message) unless head
      return "squash message #{head[0, SHORT]}" if head == live

      owe("squash message #{head[0, SHORT]}", "The squash commit message names #{head}; post one for #{live}.")
    end

    # The person clicking merge sees which issues it closes before they click.
    def closing_fact = (ClosingIssues.fact(@github, pull['body']) if merge_requested?)

    def pull = @pull ||= @github.api("repos/#{@github.repository}/pulls/#{@github.number}")

    def wip_fact(live)
      recheck_head(pull.dig('head', 'sha'), live)
      revision = WipNote.revision(pull['body'])
      return owe('no WIP', 'WIP Details is missing; publish it before stopping.') unless revision

      problem = WipNote.problem(pull['body'])
      return owe('WIP incomplete', problem) if problem
      return "WIP #{live[0, SHORT]}" if WipNote.head(revision) == live

      owe('WIP stale', "WIP Details names #{revision}, not #{live}; refresh it.")
    end

    def list = @labels.join(', ')

    def merge_requested? = @labels.any? { |label| label.casecmp?('awaiting-merge-approval') }

    def owe(fact, item)
      @owed << item
      fact
    end

    def note(fact, item)
      @notes << item
      fact
    end
  end
end
