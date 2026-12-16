# frozen_string_literal: true

require_relative 'cli_required_labels_fixture'
require_relative 'handoff_helper'
require 'shaka/hosts/claude_stop_hook_process'

class CliQaHandoffTest < Minitest::Test
  include CliRequiredLabelsFixture

  def test_an_unreadable_qa_record_keeps_the_stop_hooks_other_owed_work
    with_gate do |root, ref, _mutation|
      report = stop_handoff(root, ref, 'QA_RECORD_DENIED' => '403', 'PR_LABELS' => 'awaiting-qa')
      assert_includes report.fetch('owed'), report.fetch('requiredLabelsUnavailable')
      assert_match(/Cannot read the QA decision record/, report.fetch('requiredLabelsUnavailable'))
      assert_includes report.fetch('owed'), 'WIP Details is missing; publish it before stopping.'
      refute_includes report.fetch('owed'), 'Set the attention label for what the PR waits on.'
    end
  end

  def test_reapplying_approval_during_the_handoff_keeps_qa_pending
    with_gate do |root, ref, _mutation|
      env = qa_env(event('qa-writer'), labels: 'qa-approved,awaiting-qa')
      approved = stop_handoff(root, ref, env)
      assert_match(/Clear awaiting-qa/, approved.fetch('owed').join)

      pending = stop_handoff(root, ref, env.merge(late_reapplication(root)))
      assert_equal ['qa-approved'], pending.fetch('requiredLabelsPending')
      refute_match(/Clear awaiting-qa/, pending.fetch('owed').join)
    end
  end

  def test_a_same_sha_repush_during_permissions_keeps_handoff_pending
    with_gate do |root, ref, _mutation|
      env = qa_env(event('qa-writer'), labels: 'qa-approved,awaiting-qa')
      race = { 'QA_LATE_ACTIVITY' => File.join(root, 'repushed'), 'QA_REPUSH_AT' => '2026-11-28T12:03:00Z' }
      pending = stop_handoff(root, ref, env.merge(race))
      assert_equal ['qa-approved'], pending.fetch('requiredLabelsPending')
      refute_match(/Clear awaiting-qa/, pending.fetch('owed').join)
    end
  end

  def test_stop_reports_a_new_decision_or_warning_during_a_qa_wait
    with_gate do |root, ref, _mutation|
      env = qa_env(labels: 'awaiting-qa').merge('PR_BODY' => HandoffFixtures.description)
      assert_empty stop_owed(root, ref, env)

      decision = HandoffFixtures.description(HandoffFixtures::WIP, 'decisions' => ['Should this behavior change?'])
      assert_match(/Decisions to make/, stop_owed(root, ref, env, body: decision).join)
      warning = "#{Shaka::MergeWarningRegion::OPEN}\n#{Shaka::MergeWarningRegion::CLOSE}\n"
      assert_match(/merge warning/, stop_owed(root, ref, env, body: warning + env.fetch('PR_BODY')).join)
    end
  end

  private

  def stop_owed(root, ref, env, body: env.fetch('PR_BODY'))
    comments = JSON.generate([HandoffFixtures.usage_snapshot(HEAD, author: 'qa-writer')])
    stop_handoff(root, ref, env.merge('PR_BODY' => body, 'PR_COMMENTS' => comments)).fetch('owed')
  end

  def stop_handoff(root, ref, env)
    process = Shaka::ClaudeStopHookProcess
    path = { 'PATH' => "#{root}/fake-bin:#{ENV.fetch('PATH')}" }
    output = process::RUNNER.call(path.merge(env), RbConfig.ruby, process::HELPER, 'handoff', 'owner/repo', '1',
                                  '--head', HEAD, '--root', root, '--ref', ref, chdir: root)
    JSON.parse(output)
  end

  def late_reapplication(root)
    { 'QA_REAPPLIED' => File.join(root, 'late-reapplication'),
      'QA_LATE_EVENT' => JSON.generate([event('qa-writer', action: 'unlabeled'), event('qa-triage')]) }
  end
end

class CliQaLateReadinessTest < Minitest::Test
  include CliRequiredLabelsFixture

  LATE_READS = <<~RUBY_SCRIPT
    late = ENV.fetch('LATE_STATE')
    if ARGV[1].include?('/matching-refs/') && !ENV['QA_RECORDED']
      File.write(late, 'check failed')
    elsif ENV['REVOKE_ON_ACTIVITY'] && ARGV[1].include?('/activity?') && File.exist?(late)
      File.write(late, 'write revoked')
    elsif ARGV[0, 2] == %w[pr checks]
      File.write(late, 'write revoked') if File.exist?(late) && File.read(late) == 'writer read'
      state = File.exist?(late) && File.read(late) == 'check failed' ? 'FAILURE' : 'SUCCESS'
      rows = [{ 'name' => 'checks', 'state' => 'SUCCESS', 'bucket' => 'pass' }]
      rows << { 'name' => 'seam', 'state' => state, 'bucket' => state == 'SUCCESS' ? 'pass' : 'fail' } unless
        ARGV.include?('--required')
      puts JSON.generate(rows)
      exit 0
    elsif ARGV[1].include?('/collaborators/qa-writer/permission')
      revoked = File.exist?(late) && File.read(late) == 'write revoked'
      File.write(late, 'writer read') unless revoked
      puts JSON.generate('permission' => revoked ? 'read' : 'write', 'user' => { 'login' => 'qa-writer' })
      exit 0
    end
  RUBY_SCRIPT

  def test_an_unflagged_check_that_fails_during_qa_lookup_blocks_ask
    with_late_readiness do |root, ref, _mutation|
      env = late_environment(root, required: false)
      assert_attention_refused(root, ref, env, 'seam')
    end
  end

  def test_a_revoked_writer_cannot_authorize_the_final_handoff_or_merge
    with_late_readiness do |root, ref, mutation|
      env = late_environment(root)
      assert_attention_refused(root, ref, env, 'qa-approved')
      File.delete(env.fetch('LATE_STATE'))
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env:)
      assert_equal 'write revoked', File.read(env.fetch('LATE_STATE'))
      refute_predicate status, :success?
      assert_includes error, 'qa-approved'
      refute_path_exists mutation
    end
  end

  def test_a_writer_revoked_during_the_stop_read_cannot_clear_qa
    with_late_readiness do |root, ref, _mutation|
      env = late_environment(root).merge('REVOKE_ON_ACTIVITY' => '1')
      output, error, status = run_command('handoff', 'owner/repo', '1', '--head', HEAD,
                                          '--root', root, '--ref', ref, root:, env:)
      assert_equal 2, status.exitstatus, error
      report = JSON.parse(output)
      assert_equal ['qa-approved'], report.fetch('requiredLabelsPending')
      refute_match(/Clear awaiting-qa/, report.fetch('owed').join)
    end
  end

  private

  def with_late_readiness
    with_merge_repository(merge_policy.merge('required_checks' => ['seam'])) do |root, ref, mutation|
      qa_github(root, prefix: LATE_READS)
      yield root, ref, mutation
    end
  end

  def late_environment(root, required: true)
    labels = required ? 'awaiting-qa,qa-approved' : 'awaiting-resume'
    paths = { 'LATE_STATE' => File.join(root, 'late-state'), 'ATTENTION_LABEL' => File.join(root, 'label-write') }
    qa_env(event('qa-writer'), labels:, required:).merge(paths)
  end

  def assert_attention_refused(root, ref, env, reason)
    _, error, status = run_command('attention', 'owner/repo', '1', '--state', 'merge', '--head', HEAD,
                                   '--root', root, '--ref', ref, root:, env:)
    refute_predicate status, :success?
    assert_includes error, reason
    refute_path_exists env.fetch('ATTENTION_LABEL')
    refute_path_exists "#{env.fetch('ATTENTION_LABEL')}-deleted"
  end
end
