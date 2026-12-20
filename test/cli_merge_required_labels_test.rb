# frozen_string_literal: true

require_relative 'cli_required_labels_fixture'
require_relative 'handoff_helper'
require_relative 'settings_preview_fixture'

class CliMergeRequiredLabelsTest < Minitest::Test
  include CliRequiredLabelsFixture

  def test_missing_required_label_refuses_a_confirmed_ask_merge
    assert_qa_blocked(qa_env(labels: 'merge-approved'))
  end

  def test_a_previous_approval_does_not_cover_a_new_push
    assert_qa_blocked(qa_env(event('qa-writer', at: '2026-11-28T12:00:00Z')))
  end

  def test_equal_timestamps_do_not_establish_which_happened_first
    assert_qa_blocked(qa_env(event('qa-writer', at: PUSH)))
  end

  def test_a_triage_reapplication_does_not_reuse_the_writers_approval
    assert_qa_blocked(qa_env(event('qa-writer'), event('qa-writer', action: 'unlabeled'), event('qa-triage')))
  end

  def test_latest_removal_blocks_even_if_the_snapshot_still_carries_the_label
    assert_qa_blocked(qa_env(event('qa-writer'), event('qa-writer', action: 'unlabeled')))
  end

  def test_an_activity_read_for_a_different_head_cannot_prove_approval
    assert_qa_blocked(qa_env(event('qa-writer'), head: 'b' * 40))
  end

  def test_a_new_update_to_the_same_sha_still_needs_approval
    with_gate do |root, ref, mutation|
      env = qa_env(event('qa-writer')).merge('QA_LATE_ACTIVITY' => File.join(root, 'push-back'))
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env:)

      refute_predicate status, :success?
      assert_includes error, 'branch activity changed'
      refute_path_exists mutation
    end
  end

  def test_unbounded_label_history_cannot_prove_approval
    env = qa_env.merge('QA_PAGED_EVENT' => JSON.generate(event('qa-writer')))
    assert_qa_blocked(env, message: /PR event list exceeds 10 pages/)
  end

  def test_current_writer_approval_lets_an_ask_merge_proceed
    with_gate do |root, ref, mutation|
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env: qa_env(event('qa-writer')))

      assert_predicate status, :success?, error
      assert_path_exists mutation
    end
  end

  def test_a_confirmed_merge_removes_the_merge_wait_label
    with_gate do |root, ref, mutation|
      labels = File.join(root, 'attention-label')
      env = qa_env(event('qa-writer'), labels: 'QA-Approved,awaiting-merge-approval')
      output, error, status = run_merge(root, ref, mutation, *CONFIRMED, env: env.merge('ATTENTION_LABEL' => labels))

      assert_predicate status, :success?, error
      assert_equal 'removed: awaiting-merge-approval', JSON.parse(output).fetch('attention_labels')
      assert_equal 'awaiting-merge-approval', File.read("#{labels}-deleted")
    end
  end

  def test_a_hold_added_during_qa_verification_stops_submission
    with_gate do |root, ref, mutation|
      env = qa_env(event('qa-writer')).merge('QA_LATE_HOLD' => File.join(root, 'new-hold'))
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env:)

      refute_predicate status, :success?
      assert_match(/hold label "hold"/, error)
      refute_path_exists mutation
    end
  end

  private

  def assert_qa_blocked(env, message: /qa-approved/i)
    with_gate do |root, ref, mutation|
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env:)

      refute_predicate status, :success?
      assert_match(message, error)
      refute_path_exists mutation
    end
  end
end

class CliQaTransitionsTest < Minitest::Test
  include CliRequiredLabelsFixture

  def test_ask_handoff_labels_the_qa_wait_and_then_the_merge_wait
    with_gate do |root, ref, _mutation|
      written = File.join(root, 'attention-label')
      assert_attention(root, ref, written, 'awaiting-qa', qa_env(labels: ''))
      env = qa_env(event('qa-writer'), labels: 'qa-approved,awaiting-qa')
      assert_attention(root, ref, written, 'awaiting-merge-approval', env)
      assert_equal 'awaiting-qa', File.read("#{written}-deleted")
    end
  end

  def test_ask_handoff_ignores_a_direct_pr_trigger_without_a_record
    with_gate do |root, ref, _mutation|
      written = File.join(root, 'attention-label')
      env = qa_env(labels: 'qa-required', required: false)

      result = assert_attention(root, ref, written, 'awaiting-merge-approval', env)

      refute result.key?('requiredLabelsPending')
    end
  end

  def test_qa_handoff_works_without_choosing_ask
    with_gate do |root, ref, _mutation|
      written = File.join(root, 'attention-label')
      output, error, status = attention(root, ref, 'qa', qa_env(labels: '').merge('ATTENTION_LABEL' => written))

      assert_predicate status, :success?, error
      assert_equal ['qa-approved'], JSON.parse(output)['requiredLabelsPending']
      assert_includes File.read(written), 'awaiting-qa'
    end
  end

  def test_qa_attention_preserves_a_wait_while_a_custom_hold_is_present
    policy = merge_policy.merge('required_labels' => ['qa-approved'], 'hold_labels' => ['maintainer-hold'])
    with_merge_repository(policy) do |root, ref, _mutation|
      qa_github(root)
      written = File.join(root, 'attention-label')
      env = qa_env(labels: 'awaiting-resume,maintainer-hold').merge('ATTENTION_LABEL' => written)
      %w[qa merge].each { |state| assert_attention_held(root, ref, state, env) }
      refute_path_exists written
      refute_path_exists "#{written}-deleted"
    end
  end

  def test_qa_attention_does_not_replace_an_unanswered_decision
    with_gate do |root, ref, _mutation|
      written = File.join(root, 'attention-label')
      env = qa_env(labels: 'awaiting-answer').merge('ATTENTION_LABEL' => written)
      assert_unanswered(root, ref, 'qa', env)
      fresh = qa_env(event('qa-writer'), labels: 'qa-approved,awaiting-answer')
      assert_unanswered(root, ref, 'merge', env.merge(fresh))
      refute_path_exists written
      refute_path_exists "#{written}-deleted"
    end
  end

  def test_an_unavailable_approval_proof_replaces_the_merge_ready_label_with_qa
    with_gate do |root, ref, _mutation|
      written = File.join(root, 'attention-label')
      env = qa_env(event('qa-writer'), labels: 'qa-approved,awaiting-merge-approval', head: 'b' * 40)
      result = assert_attention(root, ref, written, 'awaiting-qa', env)
      assert_includes result.fetch('requiredLabelsUnavailable'), 'did not return branch activity'
      assert_equal 'awaiting-merge-approval', File.read("#{written}-deleted")
    end
  end

  def test_merge_attention_without_ref_cannot_skip_task_qa
    with_gate do |root, _ref, _mutation|
      written = File.join(root, 'attention-label')
      env = qa_env(labels: '').merge('ATTENTION_LABEL' => written)
      _, error, status = run_command('attention', 'owner/repo', '1', '--state', 'merge', '--root', root,
                                     '--review-waiver', 'Fixture isolates QA', root:, env:)

      refute_predicate status, :success?
      assert_includes error, 'Pass --ref'
      refute_path_exists written
    end
  end

  private

  def assert_unanswered(root, ref, state, env)
    _, error, status = attention(root, ref, state, env)
    refute_predicate status, :success?
    assert_includes error, 'awaiting-answer'
  end

  def assert_attention_held(root, ref, state, env)
    _output, error, status = attention(root, ref, state, env)

    refute_predicate status, :success?
    assert_includes error, 'maintainer-hold'
  end

  def assert_attention(root, ref, written, label, env)
    output, error, status = attention(root, ref, 'merge', env.merge('ATTENTION_LABEL' => written))

    assert_predicate status, :success?, error
    assert_includes File.read(written), label
    JSON.parse(output).tap { |result| assert_equal [label], result.fetch('labels') }
  end

  def attention(root, ref, state, env)
    run_command('attention', 'owner/repo', '1', '--state', state, '--root', root, '--ref', ref, '--head', HEAD,
                root:, env:)
  end
end

class CliQaPolicyTest < Minitest::Test
  include CliRequiredLabelsFixture
  include SettingsPreviewFixture

  def test_a_selected_settings_preview_cannot_remove_team_qa
    with_preview_merge(trusted_qa: ['qa-approved'], preview_qa: []) do |root, ref, mutation|
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env: qa_env(labels: ''))

      refute_predicate status, :success?
      assert_includes error, 'qa-approved'
      refute_path_exists mutation
      assert_equal ['qa-approved'], effective_qa_labels(root, ref)
    end
  end

  def test_preview_only_labels_do_not_replace_the_default_for_a_flagged_task
    with_preview_merge(trusted_qa: [], preview_qa: ['preview-approved']) do |root, ref, mutation|
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env: qa_env(labels: 'preview-approved'))

      refute_predicate status, :success?
      assert_includes error, 'qa-approved'
      refute_path_exists mutation
      assert_empty effective_qa_labels(root, ref)
    end
  end

  def test_selected_qa_named_hold_is_not_managed_as_a_status
    hold = ['awaiting-qa']
    with_preview_merge(trusted_qa: ['qa-approved'], preview_qa: [], preview_hold: hold) do |root, ref, mutation|
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env: qa_env(labels: ''))

      refute_predicate status, :success?
      assert_includes error, 'conflicts with the task’s QA labels'
      refute_path_exists mutation
    end
  end

  def test_attention_refreshes_checks_after_qa_verification
    assert_failed_check_keeps_attention('merge', pending: false)
    %w[qa merge].each { |state| assert_failed_check_keeps_attention(state, pending: true) }
  end

  def test_merge_attention_keeps_waiting_when_the_fresh_snapshot_has_lost_approval
    with_review_ready_qa do |root, ref, env, written|
      env['QA_LATE_REMOVAL'] = File.join(root, 'qa-removed')
      output, error, status = merge_attention(root, ref, env)

      assert_predicate status, :success?, error
      assert_equal 'qa', JSON.parse(output).fetch('state')
      assert_equal ['qa-approved'], JSON.parse(output).fetch('requiredLabelsPending')
      assert_equal ['awaiting-qa'], JSON.parse(File.read(written)).fetch('labels')
    end
  end

  def test_unavailable_writer_evidence_is_distinct_from_a_missing_approval
    with_review_ready_qa do |root, ref, env, _written|
      output, error, status = merge_attention(root, ref, env.merge('QA_PERMISSION_DENIED' => '1'))

      assert_predicate status, :success?, error
      assert_match(/permission/i, JSON.parse(output).fetch('requiredLabelsUnavailable'))
    end
  end

  def test_an_approval_reapplied_by_an_untrusted_actor_during_verification_blocks_merge
    with_review_ready_qa do |root, ref, env, _written|
      mutation = File.join(root, 'mutation.json')
      env['QA_REAPPLIED'] = File.join(root, 'qa-reapplied')
      env['QA_LATE_EVENT'] = JSON.generate(event('qa-triage'))
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env:)

      refute_predicate status, :success?
      assert_includes error, 'qa-approved'
      refute_path_exists mutation
    end
  end

  private

  def assert_failed_check_keeps_attention(state, pending:)
    with_review_ready_qa('required_checks' => ['seam']) do |root, ref, env, written|
      env.merge!(qa_env(event('qa-writer', at: PUSH), labels: 'qa-approved,awaiting-resume')) if pending
      env['QA_LATE_FAILURE'] = File.join(root, 'failed')
      _, error, status = run_command('attention', 'owner/repo', '1', '--state', state, '--root', root, '--ref', ref,
                                     root:, env:)

      refute_predicate status, :success?, state
      assert_includes error, 'seam'
      refute_path_exists written
      refute_path_exists "#{written}-deleted"
    end
  end

  def effective_qa_labels(root, ref)
    output, error, status = run_command('configure', 'settings', '--root', root, '--ref', ref, root:)

    assert_predicate status, :success?, error
    JSON.parse(output).fetch('settings').find { |row| row['key'] == 'merge.required_labels' }.fetch('effective')
  end

  def with_preview_merge(trusted_qa:, preview_qa:, preview_hold: nil)
    with_merge_repository(merge_policy.merge('required_labels' => trusted_qa)) do |root, ref, mutation|
      qa_github(root)
      data = settings(root)
      data['merge']['required_labels'] = preview_qa
      data['merge']['hold_labels'] = preview_hold if preview_hold
      select_preview(root, write_settings(root, data), default_ref: ref)
      yield root, ref, mutation
    end
  end

  def with_review_ready_qa(merge = {})
    with_merge_repository(merge_policy.merge(merge, 'required_labels' => ['qa-approved'])) do |root, ref, _mutation|
      qa_github(root)
      written = File.join(root, 'attention-label')
      env = qa_env(event('qa-writer')).merge('ATTENTION_LABEL' => written)
      yield root, ref, env, written
    end
  end

  def merge_attention(root, ref, env)
    run_command('attention', 'owner/repo', '1', '--state', 'merge', '--root', root, '--ref', ref, root:, env:)
  end
end

class CliTaskQaActivationTest < Minitest::Test
  include CliRequiredLabelsFixture

  def test_team_approval_names_leave_unflagged_tasks_on_the_ask_path
    assert_task_without_qa_merges
  end

  def test_a_triage_comment_does_not_set_the_task_requirement
    comment = { 'body' => "<!-- shaka:reply:qa-required -->\nRequire QA.", 'user' => { 'login' => 'qa-triage' } }
    assert_task_without_qa_merges(comments: [comment])
  end

  def test_an_unavailable_qa_record_blocks_submission
    with_gate do |root, ref, mutation|
      env = qa_env(labels: '', required: false).merge('QA_RECORD_DENIED' => '404')
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env:)

      refute_predicate status, :success?
      assert_includes error, 'Cannot read the QA decision record'
      refute_path_exists mutation
    end
  end

  def test_removing_the_trigger_label_does_not_remove_the_recorded_requirement
    removed = event('task-writer', action: 'unlabeled').merge('label' => { 'name' => 'qa-required' })
    with_gate do |root, ref, mutation|
      env = qa_env(removed, labels: '').merge('PR_BODY' => 'Edited by the PR author')
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env:)

      refute_predicate status, :success?
      assert_includes error, 'qa-approved'
      refute_path_exists mutation
    end
  end

  def test_a_triage_application_and_removal_do_not_record_a_requirement
    with_gate do |root, ref, mutation|
      trigger = event('qa-triage').merge('label' => { 'name' => 'qa-required' })
      removed = trigger.merge('event' => 'unlabeled')
      env = qa_env(trigger, removed, labels: 'qa-required', required: false)
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env:)

      assert_predicate status, :success?, error
      assert_path_exists mutation
    end
  end

  def test_a_flagged_task_uses_qa_approved_without_any_team_override
    with_merge_repository do |root, ref, mutation|
      qa_github(root)
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env: qa_env(labels: ''))

      refute_predicate status, :success?
      assert_includes error, 'qa-approved'
      refute_path_exists mutation
    end
  end

  private

  def assert_task_without_qa_merges(comments: [])
    with_gate do |root, ref, mutation|
      env = qa_env(labels: '', required: false).merge('PR_COMMENTS' => JSON.generate(comments))
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env:)

      assert_predicate status, :success?, error
      assert_path_exists mutation
    end
  end
end

class CliQaCleanupTest < Minitest::Test
  include CliRequiredLabelsFixture
  include SettingsPreviewFixture

  def test_cleanup_uses_the_selected_policy_before_removing_a_recorded_qa_wait
    with_gate do |root, ref, _mutation|
      env = qa_env(labels: 'awaiting-qa')
      cleanup(root, env, ref:, removed: 'awaiting-qa')
    end
  end

  def test_ref_free_cleanup_preserves_a_qa_label_until_the_policy_is_known
    with_gate do |root, _ref, _mutation|
      cleanup(root, qa_env(labels: 'awaiting-qa'), removed: nil)
    end
  end

  def test_cleanup_preserves_a_team_hold_with_the_same_name
    with_merge_repository(merge_policy.merge('hold_labels' => ['awaiting-qa'])) do |root, ref, _mutation|
      qa_github(root)
      cleanup(root, qa_env(labels: 'awaiting-qa'), ref:, removed: nil)
    end
  end

  # Closing a PR must not lift a merge hold the maintainer gave an attention label's name.
  def test_cleanup_preserves_a_team_hold_named_like_another_wait
    with_merge_repository(merge_policy.merge('hold_labels' => ['awaiting-resume'])) do |root, ref, _mutation|
      qa_github(root)
      cleanup(root, qa_env(labels: 'awaiting-resume'), ref:, removed: nil)
    end
  end

  def test_cleanup_does_not_remove_a_selected_preview_hold
    with_merge_repository do |root, ref, _mutation|
      qa_github(root)
      data = settings(root)
      data.fetch('merge')['hold_labels'] = ['awaiting-qa']
      select_preview(root, write_settings(root, data), default_ref: ref)

      env = qa_env(labels: 'awaiting-qa')
      cleanup(root, env, removed: nil)
      cleanup(root, env, ref:, removed: nil)
    end
  end

  def test_cleanup_does_not_remove_a_team_hold_omitted_by_the_preview
    with_team_hold_omitted_by_preview do |root, ref, _mutation|
      cleanup(root, qa_env(labels: 'awaiting-qa'), ref:, removed: nil)
    end
  end

  def test_an_unflagged_merge_uses_the_preview_while_cleanup_preserves_the_team_label
    with_team_hold_omitted_by_preview do |root, ref, mutation|
      env = qa_env(labels: 'awaiting-qa', required: false)
      cleanup(root, env, ref:, removed: nil)
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env:)
      assert_predicate status, :success?, error
      assert_path_exists mutation
    end
  end

  private

  def with_team_hold_omitted_by_preview
    with_merge_repository(merge_policy.merge('hold_labels' => ['awaiting-qa'])) do |root, ref, mutation|
      qa_github(root)
      data = settings(root)
      data.fetch('merge')['hold_labels'] = ['hold']
      select_preview(root, write_settings(root, data), default_ref: ref)
      yield root, ref, mutation
    end
  end

  def cleanup(root, env, removed:, ref: nil)
    written = File.join(root, 'attention-label')
    env = env.merge('ATTENTION_LABEL' => written)
    ref_flag = ref ? ['--ref', ref] : []
    _, error, status = run_command('attention', 'owner/repo', '1', '--state', 'none', '--root', root, *ref_flag,
                                   root:, env:)

    assert_predicate status, :success?, error
    deleted = "#{written}-deleted"
    return refute_path_exists deleted unless removed

    assert_equal removed, File.read(deleted)
  end
end

class CliQaActivationAtSubmitTest < Minitest::Test
  include CliRequiredLabelsFixture

  DURING_CHECKS = <<~GH
    if ARGV[0, 2] == %w[pr checks]
      File.write(ENV.fetch('QA_LATE_RECORD'), 'recorded')
    end
  GH

  QUEUE_DEFAULTS = <<~GH
    query = request.fetch('query')
    record = ENV.fetch('QA_LATE_RECORD')
    if query.include?('squashMergeCommitMessage')
      reads = record + '-defaults'
      File.open(reads, 'a') { |file| file.write('1') }
      File.write(record, 'recorded') if File.size(reads) == ENV.fetch('QA_DEFAULTS_READ', '1').to_i
      queue = { 'mergeQueue' => { 'configuration' => { 'mergeMethod' => 'SQUASH' } } }
      defaults = { 'squashMergeCommitTitle' => 'PR_TITLE', 'squashMergeCommitMessage' => 'BLANK',
                   'pullRequest' => queue }
      puts JSON.generate('data' => { 'repository' => defaults })
      exit 0
    end
    if request.fetch('query').match?(/mergePullRequest|enqueuePullRequest/)
  GH

  def test_a_requirement_recorded_while_other_merge_gates_run_still_blocks
    with_gate(prefix: DURING_CHECKS) do |root, ref, mutation|
      assert_late_requirement_blocks(root, ref, mutation)
    end
  end

  DURING_CHECK_REREAD = <<~'GH'
    record = ENV.fetch('QA_LATE_RECORD')
    before = "#{record}-empty-lookup"
    if ARGV[1].include?('/matching-refs/')
      File.write(before, 'empty lookup') unless File.exist?(record)
    elsif ARGV[0, 2] == %w[pr checks] && File.exist?(before)
      File.write(record, 'recorded')
    end
  GH

  def test_a_requirement_recorded_in_the_check_reread_stops_submission
    policy = merge_policy.merge('required_checks' => ['checks'])
    with_merge_repository(policy) do |root, ref, mutation|
      qa_github(root, prefix: DURING_CHECK_REREAD)
      assert_late_requirement_blocks(root, ref, mutation)
    end
  end

  def test_a_requirement_recorded_during_required_checks_prevents_merge_attention
    with_gate(prefix: DURING_CHECK_REREAD) do |root, ref, _mutation|
      path = File.join(root, 'attention-label')
      env = late_requirement(root).merge('ATTENTION_LABEL' => path)
      _, error, status = run_command('attention', 'owner/repo', '1', '--state', 'merge', '--head', HEAD,
                                     '--root', root, '--ref', ref, root:, env:)

      assert_path_exists env.fetch('QA_LATE_RECORD')
      refute_predicate status, :success?
      assert_includes error, 'QA'
      refute_path_exists path
    end
  end

  def test_a_requirement_recorded_while_reading_queue_defaults_blocks_enqueue
    assert_activation_during_defaults_read(1)
  end

  def test_a_requirement_recorded_during_the_last_queue_defaults_read_blocks_enqueue
    assert_activation_during_defaults_read(2)
  end

  def assert_activation_during_defaults_read(read)
    with_gate do |root, ref, mutation|
      fake = File.join(root, 'fake-bin', 'gh')
      fixture = File.read(fake).sub("'isMergeQueueEnabled' => false", "'isMergeQueueEnabled' => true")
      fixture = fixture.sub("  if request.fetch('query').include?('mergePullRequest')") { QUEUE_DEFAULTS }
      File.write(fake, fixture)

      assert_late_requirement_blocks(root, ref, mutation, defaults_read: read.to_s)
    end
  end

  def assert_late_requirement_blocks(root, ref, mutation, defaults_read: '1')
    env = late_requirement(root).merge('QA_DEFAULTS_READ' => defaults_read)
    _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env:)

    refute_predicate status, :success?
    assert_includes error, defaults_read == '2' ? 'QA became required' : 'qa-approved'
    assert_path_exists env.fetch('QA_LATE_RECORD')
    refute_path_exists mutation
  end

  def late_requirement(root)
    qa_env(labels: '', required: false).merge('QA_LATE_RECORD' => File.join(root, 'late-qa-trigger'))
  end
end

class CliQaFinalSnapshotTest < Minitest::Test
  include CliRequiredLabelsFixture

  def test_last_snapshot_approval_removal_preserves_qa_wait
    with_gate do |root, ref, _mutation|
      written = File.join(root, 'attention-label')
      removal = File.join(root, 'removed-at-attention')
      _, error, status = run_late_removal(root, ref, written, removal)

      assert_path_exists removal
      refute_predicate status, :success?
      assert_includes error, 'qa-approved'
      refute_path_exists written
      refute_path_exists "#{written}-deleted"
    end
  end

  private

  def run_late_removal(root, ref, written, removal)
    env = qa_env(event('qa-writer'), labels: 'qa-approved,awaiting-qa')
    env['ATTENTION_LABEL'] = written
    env['QA_FINAL_REMOVAL'] = removal
    run_command('attention', 'owner/repo', '1', '--state', 'merge', '--root', root, '--ref', ref, root:, env:)
  end
end

class CliQaLateReapplicationTest < Minitest::Test
  include CliRequiredLabelsFixture

  FINAL_HISTORY = <<~'GH'
    if ARGV[0] == 'api' && ARGV[1].start_with?('repos/owner/repo/issues/1/events?') && ARGV[1].end_with?('page=1')
      reapply = ENV.fetch('QA_REAPPLIED')
      counter = "#{reapply}-reads"
      reads = File.exist?(counter) ? File.read(counter).to_i : 0
      File.write(counter, reads + 1)
      if reads < 2
        puts ENV.fetch('QA_EVENTS')
        # Activation uses its own lookup. The second event read finishes the approval proof.
        File.write(reapply, ENV.fetch('QA_LATE_EVENT')) if reads == 1
        exit 0
      end
    end
  GH

  def test_reapplication_after_verification_blocks_ask_merge
    with_gate(prefix: FINAL_HISTORY) do |root, ref, mutation|
      env = late_reapplication(root)
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env:)

      assert_reapplication_refused(env, error, status)
      refute_path_exists mutation
    end
  end

  def test_reapplication_after_verification_preserves_the_qa_wait
    with_gate(prefix: FINAL_HISTORY) do |root, ref, _mutation|
      written = File.join(root, 'attention-label')
      env = late_reapplication(root).merge('ATTENTION_LABEL' => written)
      _, error, status = run_command('attention', 'owner/repo', '1', '--state', 'merge', '--root', root,
                                     '--ref', ref, root:, env:)

      assert_reapplication_refused(env, error, status)
      refute_path_exists written
      refute_path_exists "#{written}-deleted"
    end
  end

  private

  def late_reapplication(root)
    history = [event('qa-writer', action: 'unlabeled'), event('qa-triage')]
    qa_env(event('qa-writer'), labels: 'qa-approved,awaiting-qa').merge(
      'QA_REAPPLIED' => File.join(root, 'late-reapply'), 'QA_LATE_EVENT' => JSON.generate(history),
      'QA_FINAL_REAPPLICATION' => '1'
    )
  end

  def assert_reapplication_refused(env, error, status)
    assert_path_exists env.fetch('QA_REAPPLIED')
    refute_predicate status, :success?
    assert_includes error, 'qa-approved'
  end
end

class CliQaRestHandoffTest < Minitest::Test
  include CliRequiredLabelsFixture

  REST = <<~GH
    if ARGV[0, 2] == %w[api graphql] || ARGV[0, 2] == %w[pr checks]
      warn 'gh: GitHub GraphQL is not available from Claude Code sessions; use the REST API. (HTTP 403)'
      exit 1
    elsif ARGV[0, 2] == %w[api repos/owner/repo/pulls/1]
      rows = ENV.fetch('PR_LABELS').split(',').map { |name| { 'name' => name } }
      head = { 'sha' => 'a' * 40, 'ref' => 'qa/feature', 'repo' => { 'full_name' => 'fork/repo' } }
      puts JSON.generate('number' => 1, 'state' => 'open', 'draft' => false, 'head' => head,
                         'base' => { 'ref' => 'main' }, 'labels' => rows, 'body' => ENV['PR_BODY'])
      exit 0
    elsif ARGV[0] == 'api' && ARGV[1].include?('/check-runs?')
      puts JSON.generate('total_count' => 0, 'check_runs' => [])
      exit 0
    elsif ARGV[0] == 'api' && ARGV[1].include?('/status?')
      puts JSON.generate('sha' => 'a' * 40, 'total_count' => 0, 'statuses' => [])
      exit 0
    elsif ARGV[0, 2] == %w[api repos/owner/repo/branches/main]
      puts JSON.generate('protected' => false)
      exit 0
    end
  GH

  def test_qa_uses_bounded_rest_permissions_for_distinct_approvers
    with_rest_handoff do |root, ref, env|
      assert_equal %w[merge rest], rest_attention(root, ref, env).values_at('state', 'readOver')
    end
  end

  def test_rest_handoff_reports_pending_and_verified_qa_without_graphql
    with_rest_handoff do |root, ref, env|
      pending = rest_qa_handoff(root, ref, env.merge('PR_LABELS' => 'awaiting-qa'))
      assert_equal 'rest', pending.fetch('readOver')
      assert_includes pending.fetch('unknownFields'), 'isMergeQueueEnabled'
      assert_equal (1..9).map { |number| "qa-#{number}" }, pending.fetch('requiredLabelsPending')

      approved = rest_qa_handoff(root, ref, env)
      fields = %w[qaRequired requiredLabelsPending requiredLabelsUnavailable]
      assert_equal [true, nil, nil], approved.values_at(*fields)
    end
  end

  def test_one_missing_rest_permission_blocks_the_merge_handoff
    with_rest_handoff do |root, ref, env|
      result = rest_attention(root, ref, env.merge('QA_PERMISSION_DENIED' => 'qa-writer9'))

      assert_equal 'qa', result.fetch('state')
      assert_includes result.fetch('requiredLabelsUnavailable'), 'qa-writer9'
    end
  end

  def test_rest_handoff_accepts_confirmation_for_the_checked_target
    with_rest_handoff do |root, ref, env|
      env = env.merge('PR_LABELS' => "#{env.fetch('PR_LABELS')},awaiting-merge-approval",
                      'PR_BODY' => HandoffFixtures.description)
      gap = ['--usage-gap', 'No native fixture evidence']
      pending = rest_qa_handoff(root, ref, env, *gap)
      assert_match(/Confirm the merge method/, pending.fetch('owed').join)

      clear = rest_qa_handoff(root, ref, env, *gap, '--base', 'main', '--confirmed-merge-method', 'queue', exit_code: 0)
      assert_includes clear.fetch('unknownFields'), 'isMergeQueueEnabled'
      assert_match(/Only enqueue after verifying.*does not copy the PR description/, clear.fetch('notes').join)
    end
  end

  def test_a_confirmed_direct_squash_still_owes_the_current_message
    with_rest_handoff do |root, ref, env|
      env = env.merge('PR_LABELS' => "#{env.fetch('PR_LABELS')},awaiting-merge-approval")
      result = rest_qa_handoff(root, ref, env, '--base', 'main', '--confirmed-merge-method', 'squash')

      assert_match(/Publish squash commit message/, result.fetch('owed').join)
    end
  end

  def test_confirmation_for_another_base_cannot_clear_the_merge_method
    with_rest_handoff do |root, ref, env|
      env = env.merge('PR_LABELS' => "#{env.fetch('PR_LABELS')},awaiting-merge-approval")
      _, error, status = run_command('handoff', 'owner/repo', '1', '--root', root, '--ref', ref, '--head', HEAD,
                                     '--base', 'old-base', '--confirmed-merge-method', 'queue', root:, env:)

      assert_equal 1, status.exitstatus
      assert_includes error, 'confirmation must match the live head and base'
    end
  end

  private

  def with_rest_handoff
    labels = (1..9).map { |number| "qa-#{number}" }
    events = rest_approval_events(labels)
    with_merge_repository(merge_policy.merge('required_labels' => labels)) do |root, ref, _mutation|
      qa_github(root, prefix: REST)
      env = qa_env(*events, labels: labels.join(',')).merge('ATTENTION_LABEL' => File.join(root, 'attention-label'))
      yield root, ref, env
    end
  end

  def rest_approval_events(labels)
    labels.each_with_index.map do |label, index|
      event("qa-writer#{index + 1}").merge('label' => { 'name' => label })
    end
  end

  def rest_attention(root, ref, env)
    output, error, status = run_command('attention', 'owner/repo', '1', '--state', 'merge', '--root', root, '--ref',
                                        ref, root:, env:)
    assert_predicate status, :success?, error

    JSON.parse(output)
  end

  def rest_qa_handoff(root, ref, env, *extra, exit_code: 2)
    output, error, status = run_command('handoff', 'owner/repo', '1', '--qa-required', '--head', HEAD,
                                        '--root', root, '--ref', ref, *extra, root:, env:)
    assert_equal exit_code, status.exitstatus, "#{error}\n#{output}"

    JSON.parse(output)
  end
end
