# frozen_string_literal: true

require_relative 'error'
require_relative 'merge_queue_commit'

module Shaka
  # Submits an already-verified pull request through its native GitHub path.
  class MergeSubmission
    # A SquashMessage adds its headline and body; without one GitHub uses the repository default.
    MERGE_MUTATION = <<~GRAPHQL
      mutation($id: ID!, $head: GitObjectID!%<params>s) {
        mergePullRequest(input: {pullRequestId: $id, expectedHeadOid: $head, mergeMethod: SQUASH%<input>s}) {
          pullRequest { state headRefOid baseRefName merged mergeCommit { oid } }
        }
      }
    GRAPHQL

    ENQUEUE_MUTATION = <<~GRAPHQL
      mutation($id: ID!, $head: GitObjectID!) {
        enqueuePullRequest(input: {pullRequestId: $id, expectedHeadOid: $head}) {
          mergeQueueEntry {
            id position state estimatedTimeToMerge
            headCommit { oid }
            baseCommit { oid }
          }
        }
      }
    GRAPHQL

    # A SquashMessage, or nil for the repository's squash default. A merge queue takes no
    # message: it squashes with the repository default, and the result says so.
    attr_writer :message, :unflagged_policy

    def initialize(github)
      @github = github
    end

    def call(head, queue:)
      current = yield
      raise Error, 'Merge queue state changed before submission' unless current['isMergeQueueEnabled'] == queue
      return noted(merge(current.fetch('id'), head), 'applied') unless queue

      current['isInMergeQueue'] ? queued_result(current, head) : enqueue(current, head)
    rescue Error => e
      raise Error, "#{e.message}; inspect live PR state before retrying a merge"
    end

    def reconcile_queued(previous, current, head)
      entry = queued_result(previous, head).fetch('mergeQueueEntry')
      base = previous.fetch('baseRefName')
      return merged_queue_result(current, head, base, entry) if current['state'] == 'MERGED'
      return queued_result(current, head) if confirmed_queue?(current, head, base)

      if same_target?(current, head, base) && current['state'] == 'OPEN' && current['isInMergeQueue'] == false
        raise Error, 'PR left the merge queue while gates were read; retry only after a meaningful change'
      end

      raise Error, 'GitHub did not confirm the expected queued head and base'
    rescue Error => e
      raise Error, "#{e.message}; inspect live PR state before retrying a merge"
    end

    private

    def merge(id, head)
      result = @github.graphql(*merge_request(id, head))
      pr = Hash.try_convert(result['mergePullRequest'])&.fetch('pullRequest', nil)
      unless pr.is_a?(Hash) && pr['merged'] == true && pr['state'] == 'MERGED' && pr['headRefOid'] == head
        raise Error, 'GitHub did not confirm merging the expected head'
      end

      pr
    end

    def merge_request(id, head)
      return [format(MERGE_MUTATION, params: '', input: ''), { 'id' => id, 'head' => head }] unless @message

      [format(MERGE_MUTATION, params: ', $headline: String!, $body: String!',
                              input: ', commitHeadline: $headline, commitBody: $body'),
       { 'id' => id, 'head' => head, 'headline' => @message.headline, 'body' => @message.body }]
    end

    def enqueue(pull, head)
      MergeQueueCommit.refuse_copying!(@github)
      if @unflagged_policy&.call
        raise Error, 'QA became required while reading queue settings. Verify approval before retrying.'
      end

      result = @github.graphql(ENQUEUE_MUTATION, { 'id' => pull.fetch('id'), 'head' => head }, feature: 'merge_queue')
      entry = Hash.try_convert(result['enqueuePullRequest'])&.fetch('mergeQueueEntry', nil)
      raise Error, 'GitHub did not confirm enqueueing the expected head' unless valid_entry?(entry)

      confirm_queue(head, pull.fetch('baseRefName'), entry)
    end

    def confirm_queue(head, base, entry)
      current = @github.snapshot
      return merged_queue_result(current, head, base, entry) if current['state'] == 'MERGED'
      return queued_result(current, head) if confirmed_queue?(current, head, base)

      raise Error, 'GitHub did not confirm queueing the expected head and base'
    end

    def same_target?(pull, head, base)
      pull['headRefOid'] == head && pull['baseRefName'] == base
    end

    def confirmed_queue?(pull, head, base)
      same_target?(pull, head, base) && pull['state'] == 'OPEN' && pull['isMergeQueueEnabled'] == true &&
        pull['isInMergeQueue'] == true
    end

    def merged_queue_result(pull, head, base, entry)
      commit = pull.dig('mergeCommit', 'oid')
      unless same_target?(pull, head, base) && pull['merged'] == true && commit.is_a?(String) &&
             commit.match?(/\A[0-9a-f]{40}\z/i)
        raise Error, 'GitHub did not confirm the expected queued merge'
      end

      queued_result({ 'mergeQueueEntry' => entry }, head)
        .merge('state' => 'MERGED', 'mergeCommit' => { 'oid' => commit })
    end

    def queued_result(pull, head)
      entry = pull['mergeQueueEntry']
      raise Error, 'GitHub reports queue membership without a valid queue entry' unless valid_entry?(entry)

      noted({ 'submission' => 'merge_queue', 'headRefOid' => head, 'mergeQueueEntry' => entry },
            'not_applied_merge_queue')
    end

    def noted(result, outcome) = @message ? result.merge('squash_message' => outcome) : result

    # The entry's headCommit is the generated merge-group commit once checks start.
    # Use the mutation's expectedHeadOid and the PR snapshot to verify the PR head.
    def valid_entry?(entry)
      entry.is_a?(Hash) && entry['id'].is_a?(String) && !entry['id'].empty?
    end
  end
end
