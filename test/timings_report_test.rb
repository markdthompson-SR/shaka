# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'shaka/timings_report'
require 'shaka/github/timings_comment'

# Sample merged pull requests and report execution without GitHub.
module TimingsReportFixtures
  private

  def pull_with_agent_time
    session = { 'id' => 'a' * 16, 'host' => 'Codex', 'active_ms' => 900_000, 'model_ms' => 600_000, 'waiting_ms' => 0,
                'between_turns_ms' => 0, 'tools' => { 'validation' => 300_000 } }
    pull(1, '2026-11-03T12:00:00Z', [step(1000)]).tap do |made|
      made['body'] = made['body'].sub("</details>\n", "#{Shaka::AgentTime.hidden([session])}\n</details>\n")
    end
  end

  # Two with timings, one from a fork, and one without timings.
  def mixed_pulls
    [pull(1, '2026-11-03T12:00:00Z', [step(600_000, phases: { 'tests' => 400_000 }, exit: 1)]),
     pull(2, '2026-11-11T12:00:00Z', [step(200_000, phases: { 'tests' => 100_000 }), review(60_000)]),
     pull(3, '2026-11-11T13:00:00Z', [step(100_000)], cross: true), pull(4, '2026-11-11T14:00:00Z', [])]
  end

  def run_report(pulls, *extra)
    output, = capture_io do
      arguments = ['report', '--repository', 'shakacode/shaka', '--since', '2026-11-01', *extra]
      assert_equal 0, Shaka::TimingsReport.run(arguments, fetch: ->(_options) { pulls })
    end
    output
  end

  def pull(number, merged, steps, cross: false)
    timing = '<!-- task-timing {"task_started_at":"2026-11-03T10:00:00Z"} -->'
    body = "<!-- shaka:begin -->\n<!-- shaka:estimated-cost -->\n<details>\n" \
           "<summary>Timings · historical</summary>\n\n#{Shaka::TimelineSteps.hidden(steps)}\n" \
           "#{timing if number == 1}\n</details>\n<!-- shaka:end -->"
    { 'number' => number, 'url' => "https://github.com/shakacode/shaka/pull/#{number}", 'mergedAt' => merged,
      'createdAt' => '2026-11-03T11:00:00Z', 'isCrossRepository' => cross, 'body' => body }
  end

  # Its Timings section links comment 8; comment 7, posted by anyone, is linked only from quotes before and after it.
  def moved_pull
    quoted, link = [7, 8].map { |id| linking(id) }
    generated = "<summary>#{Shaka::TimingsDetails::SUMMARY} · in the timings comment</summary>\n\n#{link}"
    made = pull(1, '2026-11-03T12:00:00Z', [])
    made['body'] = made['body'].sub('<!-- shaka:begin -->', "\\0\n#{quoted}")
                               .sub('<!-- shaka:end -->', "#{generated}\n#{quoted}\n\\0")
    made.merge('comments' => [timings_comment(7, [step(9000)]), timings_comment(8, [step(600_000)])])
  end

  def linking(id)
    format(Shaka::TimingsDetails::READ_ALL, "https://github.com/shakacode/shaka/pull/1#issuecomment-#{id}")
  end

  # Its timings comment was posted before the hidden lines moved there.
  def older_pull
    comment = { 'url' => 'https://github.com/shakacode/shaka/pull/2#issuecomment-9',
                'body' => "#{Shaka::TimingsComment::TIMINGS_MARK}\n## Timings" }
    pull(2, '2026-11-11T12:00:00Z', [step(60_000)]).merge('comments' => [comment])
  end

  def timings_comment(id, steps)
    timing = '<!-- task-timing {"task_started_at":"2026-11-03T10:00:00Z"} -->'
    { 'url' => "https://github.com/shakacode/shaka/pull/1#issuecomment-#{id}",
      'body' => "#{Shaka::TimingsComment::TIMINGS_MARK}\r\n## Timings\r\n#{Shaka::TimelineSteps.hidden(steps)}\r\n#{timing}" }
  end

  def step(duration, phases: nil, exit: 0, failed: nil)
    { 'id' => format('%016x', duration), 'command' => 'evidence run', 'check' => 'validate',
      'at' => '2026-11-03T10:30:00Z', 'duration_ms' => duration, 'exit' => exit, 'phases' => phases,
      'failed_tests' => failed }.compact
  end

  def review(duration)
    { 'id' => format('%016x', duration + 1), 'command' => 'review run', 'at' => '2026-11-03T10:40:00Z',
      'duration_ms' => duration, 'exit' => 0 }
  end
end

# Merged pull requests' carried timings add up into a ranked list and a weekly trend.
class TimingsReportTest < Minitest::Test
  include TimingsReportFixtures

  def test_ranks_buckets_and_groups_weeks
    report = JSON.parse(run_report(mixed_pulls, '--format', 'json'))

    assert_equal [4, 2], report.values_at('merged_pull_requests', 'with_timings')
    assert_equal([['Validation', 800_000], ['Validation phase: tests', 500_000], ['Local review', 60_000]],
                 report['buckets'].map { |bucket| bucket.values_at('name', 'total_ms') })
    assert_equal([['2026-11-02', 1], ['2026-11-09', 0]],
                 report['weeks'].map { |week| week.values_at('week', 'failed_validations') })
  end

  # Agent working sums the agent rows, so it is left out of the ranking and kept in the weekly trend.
  def test_agent_working_stays_out_of_the_ranking
    pulls = [pull_with_agent_time]

    report = JSON.parse(run_report(pulls, '--format', 'json'))

    assert_equal(['Agent: model', 'Agent: validation', 'Validation'], report['buckets'].map { |bucket| bucket['name'] })
    assert_equal 900_000, report['weeks'].first['median_agent_working_ms']
  end

  def test_a_pull_request_that_dropped_steps_is_named_partial
    pulls = [pull(1, '2026-11-03T12:00:00Z', [step(1000)])]
    pulls.first['body'] = pulls.first['body'].sub('"dropped":0', '"dropped":3')

    assert_includes run_report(pulls), '1 kept only their latest steps, so their step totals are low.'
  end

  # Two of three pull requests had no review; the week's review median covers the one that did.
  def test_a_weekly_median_covers_only_pull_requests_with_that_step
    pulls = [pull(2, '2026-11-11T12:00:00Z', [step(1000), review(60_000)]),
             pull(5, '2026-11-11T13:00:00Z', [step(2000)]), pull(6, '2026-11-11T14:00:00Z', [step(3000)])]

    report = JSON.parse(run_report(pulls, '--format', 'json'))

    assert_equal 60_000, report['weeks'].first['median_review_ms']
  end

  def test_a_week_without_a_step_shows_no_data_rather_than_zero
    report = JSON.parse(run_report([pull(1, '2026-11-03T12:00:00Z', [step(1000)])], '--format', 'json'))

    assert_nil report['weeks'].first['median_review_ms']
    assert_includes run_report([pull(1, '2026-11-03T12:00:00Z', [step(1000)])]), '| 1s | — |'
  end

  def test_task_start_dates_the_time_to_merge
    report = JSON.parse(run_report([pull(1, '2026-11-03T12:00:00Z', [step(1000)])], '--format', 'json'))

    assert_equal 2 * 3_600_000, report['slowest'].first['task_to_merge_ms']
  end

  # Saving in GitHub's editor can leave CRLF endings, which would hide the archive guard's markers.
  def test_crlf_line_endings_with_an_archive_guard_still_read
    edited = pull_with_agent_time
    edited['body'] = Shaka::Publishing.with_archive_guard(edited['body']).gsub("\n", "\r\n")

    report = JSON.parse(run_report([edited], '--format', 'json'))

    assert_equal 1, report['with_timings']
    assert_equal 2 * 3_600_000, report.dig('slowest', 0, 'task_to_merge_ms')
    assert_equal(['Agent: model', 'Agent: validation', 'Validation'], report['buckets'].map { |b| b['name'] })
  end

  # Since the hidden lines moved to the timings comment, a description that links the comment carries none; only the
  # linked comment counts, and a pull request whose comment has none keeps its description's.
  def test_timings_come_from_the_linked_timings_comment
    report = JSON.parse(run_report([moved_pull, older_pull], '--format', 'json'))

    assert_equal 2, report['with_timings']
    assert_equal([['Validation', 660_000]], report['buckets'].map { |bucket| bucket.values_at('name', 'total_ms') })
    assert_equal 2 * 3_600_000, report['slowest'].find { it['number'] == 1 }['task_to_merge_ms']
  end

  # An update that could not list the comment rendered without its link; the author's own comment still counts.
  def test_without_a_link_the_authors_oldest_timings_comment_is_read
    author = { 'login' => 'maintainer' }
    pulled = pull(1, '2026-11-03T12:00:00Z', []).merge('author' => author)
    pulled['comments'] =
      [timings_comment(7, [step(9000)]), timings_comment(8, [step(600_000)]).merge('author' => author)]

    report = JSON.parse(run_report([pulled], '--format', 'json'))

    assert_equal([['Validation', 600_000]], report['buckets'].map { |bucket| bucket.values_at('name', 'total_ms') })
  end

  def test_a_timings_comment_the_description_does_not_link_is_not_read
    pulled = pull(1, '2026-11-03T12:00:00Z', [])
    pulled['comments'] = [timings_comment(7, [step(600_000)])]

    assert_equal 0, JSON.parse(run_report([pulled], '--format', 'json'))['with_timings']
  end

  def test_markdown_lists_the_ranked_table_first
    output = run_report([pull(1, '2026-11-03T12:00:00Z', [step(600_000)])])

    assert_includes output, '| Validation | 10m | 1 | 10m | 10m |'
    assert_includes output, '1 of 1 merged pull requests carried timings'
  end

  # The class that failed in two runs ranks first; a passing run's names and a bad name are not counted.
  def test_ranks_test_classes_by_failed_runs
    pulls = [pull(1, '2026-11-03T12:00:00Z', [step(1000, exit: 1, failed: %w[FlakyTest OtherTest]),
                                              step(2000, failed: %w[PassingTest])]),
             pull(2, '2026-11-11T12:00:00Z', [step(3000, exit: 1, failed: ['FlakyTest', 'bad name'])])]

    report = JSON.parse(run_report(pulls, '--format', 'json'))

    assert_equal([['FlakyTest', 2, 2], ['OtherTest', 1, 1]],
                 report['failing_tests'].map { |test| test.values_at('name', 'failed_runs', 'pull_requests') })
    assert_includes run_report(pulls), "| `FlakyTest` | 2 | 2 |\n| `OtherTest` | 1 | 1 |"
  end

  def test_no_failing_test_table_without_named_failures
    output = run_report([pull(1, '2026-11-03T12:00:00Z', [step(1000, exit: 1)])])

    refute_includes output, 'Test class'
  end

  def test_a_missing_gh_reports_an_error_instead_of_a_trace
    arguments = %w[report --repository shakacode/shaka --since 2026-11-01]
    _output, error = capture_io do
      assert_equal 1, Shaka::TimingsReport.run(arguments, fetch: ->(_options) { raise Errno::ENOENT, 'gh' })
    end

    assert_includes error, 'shaka timings: No such file or directory - gh'
  end

  def test_refuses_a_missing_repository_or_start
    _output, error = capture_io { assert_equal 1, Shaka::TimingsReport.run(%w[report --since 2026-11-01]) }

    assert_includes error, 'Usage: shaka timings report'
  end
end
