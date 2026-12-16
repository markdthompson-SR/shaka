# frozen_string_literal: true

require_relative 'cli_required_labels_fixture'

# The merge command reads the merge-approved label before Auto's gates when --label-approval chose Auto,
# and merges under every Auto gate once a write-access account added it.
module CliMergeLabelApprovalFixture
  include CliRequiredLabelsFixture

  MARK = 'shaka:post-implementation'
  # Answers the label, checkpoint, and changed-file reads; every other call falls through to the merge fake.
  LABEL_GH = <<~RUBY_SCRIPT
    path = ARGV[1].to_s
    finding_path = ENV['QA_RECORDED'] ? 'repos/fork/repo/activity?' : 'repos/owner/repo/git/matching-refs/'
    final_record = ENV['QA_RECORD_AFTER_REVIEW']
    if final_record && path.include?('/matching-refs/')
      File.write(final_record + '-lookup', 'looked up')
    elsif final_record && ARGV[0, 2] == %w[pr checks] && File.exist?(final_record + '-review')
      File.write(final_record, 'recorded')
    elsif ARGV[0, 2] == %w[pr checks] && ARGV.include?('--required') && ENV['QA_LATE_RECORD'] && !final_record
      count = ENV.fetch('QA_LATE_RECORD') + '-checks'
      File.write(ENV.fetch('QA_LATE_RECORD'), 'recorded') if File.exist?(count)
      File.write(count, 'checked')
    elsif ARGV[0] == 'api' && path.start_with?(finding_path) && ENV['QA_LATE_FINDING']
      finding = ENV.fetch('QA_LATE_FINDING')
      reads = finding + '-reads'
      File.open(reads, 'a') { |file| file.write('1') }
      File.write(finding, 'published') if File.size(reads) == ENV.fetch('QA_FINDING_READ', '1').to_i
    elsif ARGV[0] == 'api' && path.start_with?('repos/fork/repo/activity?') && ENV['QA_LATE_ACTIVITY']
      File.write(ENV.fetch('QA_LATE_ACTIVITY') + '-started', 'started')
    elsif ARGV[0] == 'api' && path == "repos/owner/repo/collaborators/\#{ENV.fetch('LABELER')}/permission"
      puts JSON.generate('user' => { 'login' => ENV.fetch('LABELER') }, 'permission' => ENV.fetch('PERMISSION'))
      exit 0
    elsif ARGV[0] == 'api' && path.start_with?('repos/owner/repo/issues/1/comments?')
      File.write(final_record + '-review', 'reviewed') if final_record && File.exist?(final_record + '-lookup')
      repush = ENV['QA_LATE_ACTIVITY']
      File.write(repush, 'repushed') if repush && File.exist?(repush + '-started')
      comments = JSON.parse(ENV.fetch('CHECKPOINT_COMMENTS'))
      if File.exist?(ENV.fetch('QA_LATE_FINDING', ''))
        comments << JSON.parse(ENV.fetch('QA_FINDING_COMMENT'))
      end
      puts JSON.generate(path.end_with?('page=1') ? comments : [])
      exit 0
    elsif ARGV[0] == 'api' && path.start_with?('repos/owner/repo/pulls/1/files?')
      puts JSON.generate(path.end_with?('page=1') ? [{ 'filename' => 'lib/fix.rb', 'status' => 'modified' }] : [])
      exit 0
    elsif ARGV[0, 2] == ['api', 'repos/owner/repo/pulls/1']
      puts JSON.generate('head' => { 'sha' => 'a' * 40 }, 'base' => { 'sha' => 'b' * 40 }, 'body' => ENV['PR_BODY'], 'changed_files' => 1)
      exit 0
    end
  RUBY_SCRIPT

  private

  # A trusted Ask repository whose PR carries merge-approved, added by labeler with permission.
  def labeled(labeler, permission, labels: 'merge-approved', required: false, late: nil)
    policy = merge_policy.merge('preference' => 'ask', 'auto_merge_max_risk' => 'low')
    policy['required_labels'] = ['qa-approved'] if required
    policy['required_checks'] = ['seam'] if late == :check
    with_merge_repository(policy) do |root, ref, mutation|
      qa_github(root, prefix: LABEL_GH)
      env = label_env(labeler, permission, labels, required:)
      apply_late_change(env, root, late)
      yield(*run_merge(root, ref, mutation, '--auto', '--label-approval', env:), mutation)
    end
  end

  def apply_late_change(env, root, late)
    case late
    when :check then env['QA_LATE_FAILURE'] = File.join(root, 'seam-failed')
    when :record then env['QA_LATE_RECORD'] = File.join(root, 'qa-record')
    when :record_after_review
      env['QA_LATE_RECORD'] = env['QA_RECORD_AFTER_REVIEW'] = File.join(root, 'qa-record-after-review')
    when :finding, :finding_on_second_lookup then env.update(late_finding(root, late))
    when :consent then env.merge!(late_consent(root))
    when :repush then env['QA_LATE_ACTIVITY'] = File.join(root, 'qa-repush')
    end
  end

  def late_finding(root, late)
    { 'QA_LATE_FINDING' => File.join(root, 'new-finding'), 'QA_FINDING_COMMENT' => JSON.generate(finding),
      'QA_FINDING_READ' => (late == :finding_on_second_lookup ? '2' : '1') }
  end

  def late_consent(root)
    { 'QA_REAPPLIED' => File.join(root, 'consent-reapplied'),
      'QA_LATE_EVENT' => JSON.generate(event('qa-triage').merge('label' => { 'name' => 'merge-approved' })) }
  end

  def label_env(labeler, permission, labels, required:)
    event = { 'event' => 'labeled', 'actor' => { 'login' => labeler }, 'label' => { 'name' => 'merge-approved' },
              'created_at' => '2026-11-27T20:00:00Z' }
    qa = event.merge('label' => { 'name' => 'qa-approved' }, 'created_at' => '2026-11-28T12:02:00Z')
    qa_env(event, qa, labels:, required:).merge(
      'LABELER' => labeler, 'PERMISSION' => permission,
      'CHECKPOINT_COMMENTS' => JSON.generate([checkpoint])
    )
  end

  def finding
    body = "# Local Adversarial Review\n\n<!-- shaka:local-reviewers #{HEAD} openai/codex -->\n\n" \
           "**Reviewed revision:** #{HEAD}\n\n**Outcome:** 1 finding needs attention.\n\n" \
           "REVIEWED #{HEAD} BY openai/codex EFFORT high FINDINGS 1\n"
    { 'id' => 2, 'user' => { 'login' => 'agent' }, 'body' => body }
  end

  def checkpoint
    body = "<!-- shaka:reply:post-implementation-abcdef0-0123abcd -->\nReport.\n" \
           "<!-- #{MARK}-risk low -->\n<!-- #{MARK}-adequacy adequate -->\n" \
           "<!-- #{MARK}-disposition Merge -->\n<!-- #{MARK} #{HEAD} ready -->\n"
    { 'id' => 1, 'user' => { 'login' => 'agent' }, 'body' => body, 'created_at' => '2026-11-07T00:00:00Z' }
  end
end

class CliMergeLabelApprovalTest < Minitest::Test
  include CliMergeLabelApprovalFixture

  def test_a_pr_without_the_label_is_handed_back_under_ask
    labeled('maint', 'write', labels: 'bug') do |_output, error, status, mutation|
      refute_predicate status, :success?
      assert_match(/merge-approved does not choose Auto: the PR does not carry it. Hand the PR back under Ask/, error)
      refute_path_exists mutation
    end
  end

  def test_a_writers_label_merges_under_auto_and_names_who_added_it
    labeled('maint', 'write') do |output, error, status, mutation|
      assert_predicate status, :success?, error
      assert_path_exists mutation
      assert_equal 'maint', JSON.parse(output).dig('merge_approval', 'labeled_by')
    end
  end

  def test_a_triage_label_is_refused_without_merging
    labeled('helper', 'read') do |_output, error, status, mutation|
      refute_predicate status, :success?
      assert_includes error, '"helper" added it without write access (read)'
      refute_path_exists mutation
    end
  end

  def test_merge_consent_cannot_replace_qa_and_current_qa_lets_auto_continue
    labeled('maint', 'write', required: true) do |_output, error, status, mutation|
      refute_predicate status, :success?
      assert_includes error, 'qa-approved'
      refute_path_exists mutation
    end

    labeled('maint', 'write', required: true, labels: 'merge-approved,qa-approved') do |output, error, status, mutation|
      assert_predicate status, :success?, error
      assert_path_exists mutation
      assert_equal 'maint', JSON.parse(output).dig('merge_approval', 'labeled_by')
    end
  end

  def test_auto_refuses_findings_posted_during_either_qa_activity_read
    labels = 'merge-approved,qa-approved'
    %i[finding finding_on_second_lookup].each do |late|
      labeled('maint', 'write', required: true, labels:, late:) do |_, err, status, mutation|
        refute_predicate status, :success?
        assert_includes err, '1 finding needing attention'
        refute_path_exists mutation
      end
    end
  end

  def test_unflagged_auto_refuses_findings_posted_during_the_qa_lookup
    labeled('maint', 'write', late: :finding) do |_, err, status, mutation|
      refute_predicate status, :success?
      assert_includes err, '1 finding needing attention'
      refute_path_exists mutation
    end
  end

  def test_unflagged_auto_refuses_a_finding_published_during_the_second_qa_lookup
    labeled('maint', 'write', late: :finding_on_second_lookup) do |_, error, status, mutation|
      refute_predicate status, :success?
      assert_includes error, '1 finding needing attention'
      refute_path_exists mutation
    end
  end

  def test_auto_checks_qa_activation_after_final_consent_checks
    labeled('maint', 'write', late: :record) do |_, err, status, mutation|
      refute_predicate status, :success?
      assert_includes err, 'qa-approved'
      refute_path_exists mutation
    end
  end

  def test_auto_checks_qa_activation_after_its_late_review_and_required_checks
    labeled('maint', 'write', late: :record_after_review) do |_, err, status, mutation|
      refute_predicate status, :success?
      assert_includes err, 'qa-approved'
      refute_path_exists mutation
    end
  end

  def test_auto_refuses_a_same_sha_repush_during_final_review_after_qa_proof
    labels = 'merge-approved,qa-approved'
    labeled('maint', 'write', required: true, labels:, late: :repush) do |_, err, status, mutation|
      refute_predicate status, :success?
      assert_includes err, 'branch activity changed'
      refute_path_exists mutation
    end
  end

  def test_a_seam_required_check_can_fail_during_qa_verification
    labels = 'merge-approved,qa-approved'
    labeled('maint', 'write', required: true, labels:, late: :check) do |_, err, status, mutation|
      refute_predicate status, :success?
      assert_match(/seam/, err)
      refute_path_exists mutation
    end
  end

  def test_reapplied_merge_consent_does_not_reuse_the_earlier_writer_during_qa
    labels = 'merge-approved,qa-approved'
    labeled('maint', 'write', required: true, labels:, late: :consent) do |_, error, status, mutation|
      refute_predicate status, :success?
      assert_includes error, 'merge-approved'
      refute_path_exists mutation
    end
  end
end
