# frozen_string_literal: true

require_relative 'test_helper'
require 'yaml'

# The packaged shaka/evidence workflow runs with a token that can write statuses, so it must never run PR code.
class FinishCheckWorkflowTest < Minitest::Test
  PATH = File.expand_path('../skills/shaka/config/shaka-evidence.yml', __dir__)

  def setup
    @workflow = YAML.safe_load_file(PATH)
    @job = @workflow.fetch('jobs').fetch('shaka-evidence')
  end

  def test_it_reruns_on_pr_changes_and_comment_changes
    events = @workflow.fetch(true) # YAML 1.1 reads the bare key `on` as true.
    assert_equal %w[opened synchronize reopened edited], events.dig('pull_request_target', 'types')
    assert_equal %w[created edited deleted], events.dig('issue_comment', 'types')
  end

  def test_the_only_checkout_is_shaka_at_a_pinned_commit
    checkouts = @job.fetch('steps').select { |step| step['uses'].to_s.start_with?('actions/checkout@') }
    assert_equal 1, checkouts.length
    assert_equal 'shakacode/shaka', checkouts.first.dig('with', 'repository')
    assert_equal '${{ env.SHAKA_REVISION }}', checkouts.first.dig('with', 'ref')
    assert_match(/\A(REPLACE_WITH_SHAKA_COMMIT_SHA|[0-9a-f]{40})\z/, @job.dig('env', 'SHAKA_REVISION'))
  end

  def test_it_grants_only_status_writes
    assert_equal({}, @workflow.fetch('permissions'))
    assert_equal({ 'contents' => 'read', 'issues' => 'read', 'pull-requests' => 'read', 'statuses' => 'write' },
                 @job.fetch('permissions'))
  end

  def test_run_scripts_take_no_pr_or_comment_text
    scripts = @job.fetch('steps').filter_map { |step| step['run'] }.join("\n")
    refute_match(/\$\{\{/, scripts)
    refute_match(/github\.event\.(pull_request|issue|comment)\.(body|title)|head\.ref/, File.read(PATH))
  end

  def test_only_comments_from_people_with_repository_access_recheck
    condition = @job.fetch('if')

    assert_includes condition, 'github.event.comment.author_association'
    %w[OWNER MEMBER COLLABORATOR].each { assert_includes condition, it }
    refute_includes condition, 'CONTRIBUTOR'
  end

  def test_concurrency_queues_eligible_runs_on_the_job
    refute @workflow.key?('concurrency'), 'a skipped comment run would replace a queued recheck'
    concurrency = @job.fetch('concurrency')
    assert_equal 'shaka-evidence-${{ github.event.pull_request.number || github.event.issue.number }}',
                 concurrency['group']
    refute concurrency.fetch('cancel-in-progress')
  end

  # This repository runs its own copy; a hardening edit to one copy must reach the other.
  def test_this_repository_runs_the_template_at_a_full_pin
    live = File.read(File.expand_path('../.github/workflows/shaka-evidence.yml', __dir__))
    pin = /^(\s*SHAKA_REVISION: ).*$/

    assert_match(/\A[0-9a-f]{40}\z/, YAML.safe_load(live).dig('jobs', 'shaka-evidence', 'env', 'SHAKA_REVISION'))
    assert_equal File.read(PATH).sub(pin, 'PIN'), live.sub(pin, 'PIN')
  end
end
