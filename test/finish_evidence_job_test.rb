# frozen_string_literal: true

require_relative 'finish_command_test'
require 'shaka/finish/reread'
require 'yaml'

# Each description edit a finish makes starts another run of the evidence workflow on the PR's head.
class FinishEvidenceJobTest < Minitest::Test
  include FinishCommandCapture

  RUNS = 'https://github.com/acme/app/actions/runs'

  def job(conclusion, run, link: "#{RUNS}/#{run}/job/1")
    { 'name' => 'shaka-evidence', 'head_sha' => FinishTest::HEAD, 'status' => conclusion ? 'completed' : 'queued',
      'conclusion' => conclusion, 'details_url' => link }
  end

  # `listed` are the run ids GitHub names for the evidence workflow; nil makes that read fail.
  def plan(*jobs, listed: [1, 2, 3])
    pages = FinishCommandCapture::NO_CHECKS.merge('check-runs' => { 'total_count' => jobs.size, 'check_runs' => jobs })
    runner = listing(listed, finish_runner(FinishTest::PULL, checks: pages))
    output, = capture { Shaka::Finish::Command.run(['acme/app', '7', '--reread'], runner:) }
    JSON.parse(output).merge('merge_base' => 'c' * 40)
  end

  def listing(ids, other)
    body = JSON.generate('workflow_runs' => Array(ids).map { |id| { 'id' => id } })
    lambda do |argv, **options|
      next other.call(argv, **options) unless argv[2].to_s.include?('/actions/workflows/shaka-evidence.yml/runs?')

      @asked = argv[2]
      [body, '', FinishTest::STATUS.new(ids ? 0 : 1)]
    end
  end

  def action(before, after) = Shaka::Finish::Reread.decide(before, after)['action']

  def test_new_runs_of_the_evidence_workflow_do_not_ask_for_a_refresh
    after = plan(job('success', 1), job('cancelled', 2), job(nil, 3))

    assert_equal 'continue', action(plan(job('success', 1)), after)
    assert_equal({ 'pass' => 1, 'cancel' => 1, 'pending' => 1 }, after.dig('hosted_checks', 'counts'))
    assert_equal [{ 'name' => 'shaka-evidence', 'link' => "#{RUNS}/3/job/1" }], after.dig('hosted_checks', 'pending')
    assert_includes @asked, "head_sha=#{FinishTest::HEAD}"
  end

  # A failed run can leave the status unwritten.
  def test_a_failed_evidence_run_still_asks_for_a_refresh
    assert_equal 'refresh', action(plan(job('success', 1)), plan(job('success', 1), job('failure', 2)))
  end

  def test_a_same_named_check_from_elsewhere_still_asks_for_a_refresh
    ["#{RUNS}/9/job/1", 'https://github.com/other/app/actions/runs/2/job/1', 'https://ci.example/2', nil].each do |link|
      assert_equal 'refresh', action(plan, plan(job(nil, 2, link:))), link.inspect
    end
  end

  def test_unreadable_runs_keep_the_refresh
    assert_equal 'refresh', action(plan(listed: nil), plan(job(nil, 2), listed: nil))
  end

  def test_no_evidence_job_makes_no_extra_request
    plan

    assert_nil @asked
  end

  def test_the_job_name_matches_the_packaged_workflow
    workflow = File.expand_path('../skills/shaka/config/shaka-evidence.yml', __dir__)

    assert_equal [Shaka::Finish::EvidenceRuns::JOB], YAML.safe_load_file(workflow).fetch('jobs').keys
  end
end
