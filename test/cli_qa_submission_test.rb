# frozen_string_literal: true

require_relative 'cli_required_labels_fixture'

module CliQaQueueFixture
  QUEUE_RESPONSE = <<~'GH'
    query = request.fetch('query')
    entry = { 'id' => 'queue-fixture', 'headCommit' => { 'oid' => head } }
    settings_reads = ENV['QA_QUEUE_SETTINGS_READS']
    if query.include?('squashMergeCommitMessage')
      count = File.exist?(settings_reads.to_s) ? File.read(settings_reads).to_i : 0
      File.write(settings_reads, count + 1) if settings_reads
      queue = { 'mergeQueue' => { 'configuration' => { 'mergeMethod' => 'SQUASH' } } }
      unsafe = count.positive? || File.exist?(ENV.fetch('QA_QUEUE_CHANGED', ''))
      defaults = { 'squashMergeCommitTitle' => 'PR_TITLE', 'squashMergeCommitMessage' => unsafe ? 'PR_BODY' : 'BLANK',
                   'pullRequest' => queue }
      puts JSON.generate('data' => { 'repository' => defaults })
      exit 0
    elsif query.include?('enqueuePullRequest')
      File.write(ENV.fetch('MUTATION_FILE'), JSON.generate(request))
      puts JSON.generate('data' => { 'enqueuePullRequest' => { 'mergeQueueEntry' => entry } })
      exit 0
    elsif File.exist?(ENV.fetch('MUTATION_FILE'))
      pull.merge!('isInMergeQueue' => true, 'mergeQueueEntry' => entry)
    elsif File.exist?(settings_reads.to_s) && File.read(settings_reads).to_i == 2
      observed = "#{settings_reads}-queued"
      pull.merge!('isInMergeQueue' => true, 'mergeQueueEntry' => entry) if !File.exist?(observed) || ENV['QA_STAYS_QUEUED']
      File.write(observed, 'observed')
    end
    if request.fetch('query').include?('mergePullRequest')
  GH

  private

  def enable_queue(root)
    path = File.join(root, 'fake-bin', 'gh')
    fake = File.read(path).sub("'isMergeQueueEnabled' => false", "'isMergeQueueEnabled' => true")
    File.write(path, fake.sub("  if request.fetch('query').include?('mergePullRequest')") { QUEUE_RESPONSE })
  end
end

class CliQaSubmissionTest < Minitest::Test
  include CliRequiredLabelsFixture
  include CliQaQueueFixture

  REPUSH_AT = '2026-11-28T12:03:00Z'
  REAPPROVED_AT = '2026-11-28T12:04:00Z'

  FINAL_ACTIVITY = <<~GH
    seen = ENV.fetch('QA_ACTIVITY_READ')
    repushed = ENV.fetch('QA_FINAL_REPUSH')
    if ARGV[0, 2] == %w[pr checks] && File.exist?(seen)
      File.write(repushed, 'pushed')
    elsif ARGV[0] == 'api' && ARGV[1].start_with?('repos/fork/repo/activity?')
      activity = JSON.parse(ENV.fetch('QA_ACTIVITY')).first
      activity.merge!('id' => 2, 'timestamp' => ENV.fetch('QA_REPUSH_AT')) if File.exist?(repushed)
      File.write(seen, 'read')
      puts JSON.generate([activity])
      exit 0
    end
  GH

  LATE_QUEUE_CHANGE = <<~'GH'
    marker = ENV.fetch('QA_QUEUE_CHANGED')
    if ARGV[1].to_s.include?('git/matching-refs/') && !ENV['QA_RECORDED']
      File.write(marker, 'unsafe')
    elsif ARGV[1].to_s.start_with?('repos/fork/repo/activity?')
      seen = "#{marker}-activity"
      File.write(marker, 'unsafe') if File.exist?(seen)
      File.write(seen, 'seen')
    end
  GH

  def test_a_same_sha_repush_during_final_checks_needs_new_approval_for_merge_or_enqueue
    [false, true].each do |queue|
      with_gate(prefix: FINAL_ACTIVITY) do |root, ref, mutation|
        enable_queue(root) if queue
        assert_repush_refused(root, ref, mutation)
        assert_reapproved(root, ref, mutation, queue:)
      end
    end
  end

  def test_unsafe_queue_defaults_allow_observation_only
    [false, true].each do |stays|
      with_gate do |root, ref, mutation|
        enable_queue(root)
        env = qa_env(event('qa-writer')).merge('QA_QUEUE_SETTINGS_READS' => File.join(root, 'queue-reads'),
                                               'QA_STAYS_QUEUED' => ('1' if stays))
        assert_observation_only(root, ref, mutation, env, stays:)
      end
    end
  end

  def test_last_enqueue_check_refuses_unsafe_defaults_changed_during_qa_reads
    [false, true].each do |required|
      with_gate(prefix: LATE_QUEUE_CHANGE) do |root, ref, mutation|
        enable_queue(root)
        assert_late_unsafe_defaults_block(root, ref, mutation, required:)
      end
    end
  end

  private

  def assert_late_unsafe_defaults_block(root, ref, mutation, required:)
    marker = File.join(root, 'queue-changed')
    env = qa_env(event('qa-writer'), required:).merge('QA_QUEUE_CHANGED' => marker)
    _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env:)

    assert_path_exists marker
    refute_path_exists mutation
    refute_predicate status, :success?
    assert_includes error, 'merge queue copies the PR description'
  end

  def assert_observation_only(root, ref, mutation, env, stays:)
    output, error, status = run_merge(root, ref, mutation, *CONFIRMED, env:)

    assert_path_exists "#{env.fetch('QA_QUEUE_SETTINGS_READS')}-queued"
    refute_path_exists mutation
    if stays
      assert_predicate status, :success?, error
      assert_equal 'queue-fixture', JSON.parse(output).dig('mergeQueueEntry', 'id')
    else
      refute_predicate status, :success?
      assert_includes error, 'left the merge queue'
    end
  end

  def assert_repush_refused(root, ref, mutation)
    env = activity_env(root, qa_env(event('qa-writer')))
    _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env:)

    refute_predicate status, :success?
    assert_includes error, 'branch activity changed'
    assert_path_exists env.fetch('QA_FINAL_REPUSH')
    refute_path_exists mutation
  end

  def assert_reapproved(root, ref, mutation, queue:)
    env = activity_env(root, qa_env(event('qa-writer', at: REAPPROVED_AT)))
    _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env:)

    assert_predicate status, :success?, error
    request = JSON.parse(File.read(mutation))
    assert_includes request.fetch('query'), queue ? 'enqueuePullRequest' : 'mergePullRequest'
    assert_equal HEAD, request.dig('variables', 'head')
  end

  def activity_env(root, env)
    env.merge('QA_ACTIVITY_READ' => File.join(root, 'activity-read'), 'QA_REPUSH_AT' => REPUSH_AT,
              'QA_FINAL_REPUSH' => File.join(root, 'repushed'))
  end
end

class CliQaUnflaggedSubmissionTest < Minitest::Test
  include CliRequiredLabelsFixture

  LATE_UNFLAGGED_HOLD = <<~GH
    if ARGV[1].to_s.include?('git/matching-refs/') && !ENV['QA_RECORDED']
      File.write(ENV.fetch('QA_LATE_HOLD'), 'held')
    end
  GH

  def test_unflagged_submission_stops_when_a_hold_arrives_during_the_qa_lookup
    with_gate(prefix: LATE_UNFLAGGED_HOLD) do |root, ref, mutation|
      env = qa_env(required: false, labels: '').merge('QA_LATE_HOLD' => File.join(root, 'hold'))
      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env:)

      assert_path_exists env.fetch('QA_LATE_HOLD')
      refute_predicate status, :success?
      assert_includes error, 'hold'
      refute_path_exists mutation
    end
  end
end
