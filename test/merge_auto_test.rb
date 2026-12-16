# frozen_string_literal: true

require_relative 'merge_test'
require 'shaka/merge_required_labels'
require 'shaka/task_qa'

# Under Auto every check on the head must pass, not only the required ones, and a confirmed
# merge carries the auto-merged label.
class MergeAutoTest < Minitest::Test
  include MergeFixtures

  # Records label calls; `failing` lists the paths that answer with a GitHub error.
  module LabelApi
    attr_accessor :failing

    def api_calls = (@api_calls ||= [])

    def api(path, method: 'GET', fields: {}, expected: Hash)
      api_calls << [method, path, fields]
      status = (failing || {})[[method, path]]
      raise Shaka::Error.new("HTTP #{status}", http_status: status) if status

      expected == Array ? [] : {}
    end
  end

  LABELS = 'repos/owner/repo/issues/42/labels'

  def setup
    super
    @client.extend(LabelApi)
    @client.head_checks = [passing('Validate'), passing('windows')]
    @merge.auto = true
  end

  def test_merges_and_labels_when_every_check_passed
    result = merge

    assert_equal 'MERGED', result.fetch('state')
    assert_equal 'applied', result.fetch('auto_merged_label')
    assert_includes @client.api_calls, ['POST', LABELS, { labels: ['auto-merged'] }]
  end

  def test_qa_activated_during_the_final_findings_read_blocks_merge
    @merge = Shaka::Merge.new(@client, review: { required: 'none' })
    @merge.auto = true
    record_qa_during_review
    @merge.required_label_policy = lambda do
      Shaka::MergeRequiredLabels.new(@client, ['qa-approved']) if Shaka::TaskQa.new(@client).required?
    end

    assert_blocked(/Waiting for required labels.*qa-approved/)
  end

  def test_refuses_a_failing_or_pending_check_that_is_not_required
    [{ 'state' => 'FAILURE', 'bucket' => 'fail' }, { 'state' => 'PENDING', 'bucket' => 'pending' }].each do |row|
      @client.head_checks = [passing('Validate'), row.merge('name' => 'windows')]

      assert_blocked(/every check on the head passed; not passing: windows \(#{row['state']}\)/)
      assert_empty @client.api_calls
    end
  end

  def test_skipped_and_neutral_checks_count_as_passing
    @client.head_checks = [passing('Validate'), { 'name' => 'docs', 'state' => 'SKIPPED', 'bucket' => 'skipping' },
                           { 'name' => 'lint', 'state' => 'NEUTRAL', 'bucket' => 'skipping' }]

    assert_equal 'applied', merge.fetch('auto_merged_label')
  end

  def test_refuses_unstable_although_the_seam_waits_for_one_review
    @merge = Shaka::Merge.new(@client, seam_wait: 'one')
    @merge.auto = true
    @client.snapshots = [snapshot.merge('mergeStateStatus' => 'UNSTABLE')]

    assert_blocked(/not CLEAN: "UNSTABLE"/)
  end

  def test_a_label_failure_reports_the_merge_it_cannot_undo
    @client.failing = { ['POST', LABELS] => 403 }

    result = merge

    assert_equal 'MERGED', result.fetch('state')
    assert_match(/\Afailed: HTTP 403/, result.fetch('auto_merged_label'))
  end

  def test_an_unexpected_label_error_still_reports_the_merge
    @client.define_singleton_method(:api) { |*, **| raise Errno::ECONNRESET }

    result = merge

    assert_equal 'MERGED', result.fetch('state')
    assert_match(/\Afailed: /, result.fetch('auto_merged_label'))
  end

  def test_creates_the_repository_label_when_missing
    @client.failing = { ['GET', 'repos/owner/repo/labels/auto-merged'] => 404 }

    assert_equal 'applied', merge.fetch('auto_merged_label')
    assert(@client.api_calls.any? { |method, path, _| method == 'POST' && path == 'repos/owner/repo/labels' })
  end

  # A queue base reports BLOCKED until the queue runs, so Auto enqueues there once every head check passed.
  def test_a_queued_pull_request_is_not_labeled_until_it_merges
    entry = queue_entry
    ready = snapshot.merge('isMergeQueueEnabled' => true, 'mergeStateStatus' => 'BLOCKED')
    @client.snapshots = [ready, ready, ready.merge('isInMergeQueue' => true, 'mergeQueueEntry' => entry)]
    @client.mutation_result = { 'enqueuePullRequest' => { 'mergeQueueEntry' => entry } }

    assert_equal 'not_applied_merge_queue', merge.fetch('auto_merged_label')
    assert_empty @client.api_calls
  end

  def test_without_auto_optional_checks_and_labels_are_left_alone
    @merge.auto = false
    @client.head_checks = [{ 'name' => 'windows', 'state' => 'FAILURE', 'bucket' => 'fail' }]
    @client.snapshots = [snapshot.merge('mergeStateStatus' => 'UNSTABLE')]

    refute merge.key?('auto_merged_label')
    assert_empty @client.api_calls
  end

  private

  def record_qa_during_review
    refs = []
    record = { 'ref' => 'refs/shaka/qa-required/42/decision', 'object' => { 'type' => 'commit', 'sha' => 'b' * 40 } }
    @client.define_singleton_method(:issue_comments) do
      refs.replace([record])
      comments
    end
    @client.define_singleton_method(:api_list) { |_path| refs.dup }
  end

  def passing(name) = { 'name' => name, 'state' => 'SUCCESS', 'bucket' => 'pass' }

  def merge = @merge.call(head: HEAD, base: BASE, walkthrough: 17)
end

class MergeAutoFinalReviewTest < Minitest::Test
  include MergeFixtures

  def test_auto_refuses_findings_published_during_the_final_risk_check
    @merge.auto = true
    @merge.risk_gate = risk_gate_that_publishes_findings

    assert_blocked(/The local review still has 1 finding/)
  end

  def test_enqueue_reports_an_independently_queued_head_without_resubmitting
    ready = snapshot.merge('isMergeQueueEnabled' => true)
    @client.snapshots = [ready, ready.merge('isInMergeQueue' => true, 'mergeQueueEntry' => queue_entry)]
    @client.queue_settings['squashMergeCommitMessage'] = 'PR_BODY'

    result = @merge.call(head: HEAD, base: BASE, walkthrough: 17)

    assert_equal 'merge_queue', result.fetch('submission')
    assert_equal HEAD, result.fetch('headRefOid')
    assert_empty @client.mutations
  end

  def test_enqueue_reports_an_entry_created_during_an_unsafe_defaults_read
    ready = snapshot.merge('isMergeQueueEnabled' => true)
    queued = ready.merge('isInMergeQueue' => true, 'mergeQueueEntry' => queue_entry)
    @client.snapshots = [ready, ready, queued]
    @client.queue_settings['squashMergeCommitMessage'] = 'PR_BODY'

    assert_queue_result(@merge.call(head: HEAD, base: BASE, walkthrough: 17), queue_entry)
    assert_empty @client.mutations
  end

  def test_enqueue_refuses_queue_defaults_that_change_during_final_preparation
    @client.snapshots = [snapshot.merge('isMergeQueueEnabled' => true)]
    @merge.risk_gate = risk_gate_that_changes_queue_defaults

    assert_blocked(/merge queue copies the PR description/)
  end

  def test_a_base_change_that_grows_the_diff_during_qa_proof_still_needs_confirmation
    ready = snapshot
    @client.snapshots = [ready, ready, ready.merge('changedFiles' => 30)]
    client = @client
    approval = Object.new
    approval.define_singleton_method(:verify_and_refresh!) do |_pull, **, &check|
      check.call
      client.snapshot
    end
    @merge.required_label_policy = -> { approval }

    assert_blocked(/PR exceeds merge limits \(changed_files 30 > 29\)/)
  end

  private

  def risk_gate_that_changes_queue_defaults
    reads = 0
    risk_gate = Object.new
    risk_gate.define_singleton_method(:verify!) do |client, _head|
      client.queue_settings['squashMergeCommitMessage'] = 'PR_BODY' if (reads += 1) == 2
    end
    risk_gate
  end

  def risk_gate_that_publishes_findings
    body = "<!-- shaka:reply:local-review-loop-abc-def -->\n# Local Adversarial Review\n\n" \
           "<!-- shaka:local-reviewers #{HEAD} openai/codex -->\n\n" \
           "**Reviewed revision:** #{HEAD}\n\n**Outcome:** 1 finding needs attention.\n\n" \
           "REVIEWED #{HEAD} BY openai/codex EFFORT high FINDINGS 1\n"
    reads = 0
    risk_gate = Object.new
    risk_gate.define_singleton_method(:verify!) do |client, _head|
      client.comments << { 'body' => body, 'user' => { 'login' => 'shaka-agent' } } if (reads += 1) == 2
    end
    risk_gate
  end
end
