# frozen_string_literal: true

require_relative 'local_review_comment_test'

class LocalReviewReportFallbackTest < Minitest::Test
  include LocalReviewCommentFixture

  PRIOR = '[Earlier attested review ledger](https://github.com/o/r/pull/7#issuecomment-1234567890)'

  def test_a_full_size_report_uses_the_existing_body_when_the_backlink_cannot_fit
    original = review(1).send(:main_part, 0)
    full = review(65_537 - original.size)
    part, = full.parts(prior_ledger: PRIOR)

    assert_equal 65_536, part.size
    assert_equal full.send(:main_part, 0).body, part.body
  end

  def test_a_report_near_the_archive_limit_keeps_the_existing_foldable_body
    original = review(1).send(:main_part, 0)
    full = review(65_537 - archived_size(original))
    part, = full.parts(archive: history.method(:archive_size))

    assert_equal 65_536, archived_size(part)
    assert_equal full.send(:main_part, 0).body, part.body
  end

  def test_reports_below_the_actual_archive_limit_keep_the_fields
    full = review(63_000)
    part, = full.parts(prior_ledger: PRIOR, archive: history.method(:archive_size))

    assert_operator part.size, :>, 63_536
    assert_operator history.archive_size(part.marked_body), :<=, 65_536
    assert_includes part.body, PRIOR
    assert_includes part.body, '**Cap outcome:**'
  end

  private

  def review(length)
    evidence = report(body: "#{'x' * length}\n", reviewer: 'xai/grok', findings: 0)
    entry = { 'head' => HEAD, 'reviewer' => 'xai/grok', 'report' => evidence,
              'findings' => [], 'coverage' => 'verified' }
    content = { 'rounds' => [entry], 'local_max_rounds' => 8 }
    Shaka::LocalReviewLoopComment.new(content, repository: 'o/r', published: ->(_) { false },
                                               usage_url: 'https://github.com/o/r/pull/7')
  end

  def archived_size(part)
    history.send(:revised_body, part.marked_body, 2).size
  end

  def history
    github = Struct.new(:repository, :number).new('o/r', 7)
    Shaka::LocalReviewHistory.new(github)
  end
end

class LocalReviewBudgetPublicationTest < Minitest::Test
  include LocalReviewCommentFixture

  def test_actual_publication_shows_failed_starts_and_the_execution_bound
    content = { 'rounds' => [round(findings: [NIT.merge('class' => 'defect')])],
                'local_max_rounds' => 3, 'task_budget' => budget(3, 3) }
    body = publish(content).split('<details>').first
    assert_includes body, '3 of 3 execution slots used'
    assert_includes body, 'Approved continuation'
    assert_includes body, '## Loop bound reached'
    assert_includes body, 'task execution budget (3)'
    assert_includes body, 'Ready task-reassessment prompt'
    assert_includes body, '**Reviewer starts:** at least 1 (1 completed)'
    assert_includes body, '**Cap outcome:** task execution budget was reached with 1 unresolved defect.'
  end

  def test_report_separates_reviewed_commits_and_reviewer_starts_at_the_cap
    other = round(reviewer: 'anthropic/claude',
                  report: report(reviewer: 'anthropic/claude', findings: 0), findings: [])
    content = { 'rounds' => [round, other], 'local_max_rounds' => 1, 'failed_review_starts' => 1 }
    body = Shaka::LocalReviewLoopComment.new(content).render.split('<details>').first

    assert_includes body, '**Commits reviewed:** 1'
    assert_includes body, '**Reviewer starts:** at least 3 (2 completed)'
    assert_includes body, '**Cap outcome:** round cap (1 commit) was reached with no unresolved defects recorded.'
  end

  def test_a_report_without_a_ledger_does_not_imply_reserved_starts
    body = publish({ 'rounds' => [round] }).split('<details>').first

    assert_includes body, '**Reviewer starts:** at least 1 (1 completed)'
    assert_includes body, '**Cap outcome:** no round cap recorded.'
  end

  def test_a_recorded_cap_of_eight_reports_the_applied_limit
    defect = NIT.merge('class' => 'defect', 'disposition' => 'open')
    rounds = (1..8).map do |number|
      head = number.to_s * 40
      findings = number == 8 ? [defect] : []
      round(head, report: report(head, findings: findings.size), findings:)
    end
    body = Shaka::LocalReviewLoopComment.new({ 'rounds' => rounds, 'local_max_rounds' => 8 }).render

    assert_includes body, 'round cap (8 commits) was reached with 1 unresolved defect.'
    assert_includes body, '## Loop bound reached'
  end

  def test_remaining_slots_do_not_show_the_bound_warning
    content = { 'rounds' => [round(findings: [NIT.merge('class' => 'defect')])],
                'local_max_rounds' => 3, 'failed_review_starts' => 1, 'task_budget' => budget(2, 3) }
    body = publish(content)
    assert_includes body, '2 of 3 execution slots used'
    assert_includes body, '**Cap outcome:** task execution budget has slots remaining.'
    refute_includes body, 'Loop bound reached'
  end

  def test_publication_counts_attempts_and_skips_failures_before_launch
    content = { 'id' => '111111111111', 'rounds' => [round], 'task_budget' => budget(3, 3) }
    attempts = [attempt(id: nil), attempt(id: '222222222222'), attempt(started: false), attempt,
                attempt.except('reviewer_started'), attempt.merge('status' => 'completed')]
    assert_includes publish(content, attempts:), '**Reviewer starts:** at least 2 (1 completed)'
    assert_includes publish(content.except('id'), attempts:), '**Reviewer starts:** at least 1 (1 completed)'
  end

  def test_several_reviewers_of_one_commit_can_exhaust_the_execution_budget
    defect = NIT.merge('class' => 'defect')
    other = round(reviewer: 'anthropic/claude', report: report(reviewer: 'anthropic/claude'), findings: [defect])
    content = { 'rounds' => [round(findings: [defect]), other],
                'local_max_rounds' => 2, 'task_budget' => budget(2, 2) }
    body = Shaka::LocalReviewLoopComment.new(content, subject: ->(_) { 'Subject' }).render
    assert_includes body, '2 of 2 execution slots used'
    assert_includes body, 'Loop bound reached'
  end

  def test_malformed_budgets_refuse_publication_before_any_comment_is_written
    [nil, false, {}, 'broken', budget(0, 1)].each do |record|
      github = LocalReviewPublishTest::FakeGitHub.new
      status, error = failed_publication(record, github)
      assert_equal 1, status
      assert_includes error, 'Invalid task review budget'
      assert_empty github.replies
    end
  end

  private

  def attempt(id: '111111111111', started: true)
    { 'attempted' => true, 'ledger_id' => id, 'reviewer_started' => started, 'status' => 'not_completed' }
  end

  def failed_publication(record, github)
    Tempfile.create(['budget-', '.json']) do |file|
      file.write(JSON.generate('rounds' => [round], 'task_budget' => record))
      file.close
      _output, error = capture_io do
        @status = Shaka::LocalReview.run(['publish', 'o/r', '7', '--content-file', file.path], github:)
      end
      [@status, error]
    end
  end

  def budget(used, limit) = { 'used' => used, 'limit' => limit, 'reason' => 'Approved continuation' }

  def publish(content, attempts: nil)
    github = LocalReviewPublishTest::FakeGitHub.new
    Dir.mktmpdir do |directory|
      path = File.join(directory, 'budget.json')
      File.write(path, JSON.generate(content))
      File.write("#{path}.attempts.jsonl", "#{attempts.map(&:to_json).join("\n")}\n") if attempts
      capture_io { @status = Shaka::LocalReview.run(['publish', 'o/r', '7', '--content-file', path], github:) }
      assert_equal 0, @status
      github.replies.last.last
    end
  end
end
