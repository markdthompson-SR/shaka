# frozen_string_literal: true

require_relative 'cli_description_decisions_test'
require_relative 'agent_time_fixture'
require 'shaka/publication/task_timing'
require 'shaka/publication/timeline_steps'
require 'shaka/publication/throughput_stats'
require 'shaka/github/timings_comment'
require 'shaka/timings_report'

# Shared helpers for CLI description timings tests.
module CliDescriptionTimingsRun
  include RepositoryConfigTestHelpers
  include CliOpeningCheckFakes
  include CliDescriptionDecisionsRun
  include AntigravityAgentTimeFixture

  COMMAND = CliDescriptionDecisionsTest::COMMAND
  ROOT = CliDescriptionDecisionsTest::ROOT
  SUMMARY = 'Timings sit beside usage.'
  HEAD = 'a' * 40
  CLEAR_HOSTS = Shaka::PublisherAttribution::HOST_VARIABLES.to_h { |key| [key, nil] }.freeze
  ANTIGRAVITY_REDACTED = /SENSITIVE|#{Regexp.escape(AntigravityAgentTimeFixture::CONVERSATION)}/

  def description_content
    super.merge('task_started_at' => @task_started_at,
                'details' => [{ 'summary' => 'Capture limits', 'body' => 'Fixture capture evidence.' }],
                **(@summary ? { 'summary' => @summary } : {}))
  end

  private

  def publish_timings(env = {})
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        _output, error, status = run_description(dir, root:, decisions: [], env: block_given? ? yield(dir) : env)
        assert_predicate status, :success?, error
        File.read(File.join(dir, 'published.md'))
      end
    end
  end

  # A Claude Code session whose transcript the description reads.
  def session_env(dir)
    write_transcript(dir, claude_records)
    CLEAR_HOSTS.merge('CLAUDE_CODE_SESSION_ID' => SESSION, 'CLAUDE_CONFIG_DIR' => dir)
  end

  # An Antigravity session whose transcript the description reads.
  def antigravity_session_env(dir)
    write_antigravity_transcript(dir, antigravity_records)
    CLEAR_HOSTS.merge('ANTIGRAVITY_CONVERSATION_ID' => CONVERSATION, 'ANTIGRAVITY_APP_DATA_DIR' => dir)
  end

  def fake_gh = DESCRIPTION_GH
end

# The published description carries the timings the helper read from the label timeline.
class CliDescriptionTimingsTest < Minitest::Test
  include CliDescriptionTimingsRun

  def test_description_shows_the_timings_read_from_the_label_timeline
    published = publish_timings
    assert_includes published, '<summary>Timings · 10m between checkpoints ·'
    assert_match(/\| Waiting on a person: answer \| 2026-10-18 08:10 \| [^|]+ \(resumed\) \|/, published)
    assert_includes published, '**Totals:**'
    refute_includes published, '[Timings]('
    refute_includes published, '**Time:**'
  end

  def test_description_lists_logged_steps_and_keeps_the_carried_ones
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        _output, error, status = run_description(dir, root:, decisions: [], env: steps_env(dir))

        assert_predicate status, :success?, error
        published = File.read(File.join(dir, 'published.md'))
        assert_includes published, '**Measured steps:** Validation 13m (1 run) · Local review 58s (1 run on 1 commit)'
        assert_equal 2, Shaka::TimelineSteps.read(published).first.size
      end
    end
  end

  def test_description_counts_work_before_the_first_commit_and_validation
    @task_started_at = '2026-10-18T07:00:00Z'
    assert_includes publish_timings { |dir| steps_env(dir) }, '**Before first recorded validation:** 1h 5m'
  end

  def test_publication_groups_metadata_but_leaves_change_evidence_and_cost_visible
    assert_metrics_layout(publish_timings)
  end

  def test_a_saved_start_after_pr_opening_is_discarded
    @task_started_at = '2026-10-18T07:00:00Z'
    earlier_body = publish_timings.gsub("\n", "\r\n")
    assert_equal Time.iso8601(@task_started_at), Shaka::TaskTiming.read(earlier_body, Time.now.utc)['task_started_at']
    @task_started_at = nil
    refreshed = publish_timings('EXISTING_BODY' => earlier_body, 'PR_TIMELINE_OPENED' => '2026-10-18T06:30:00Z')
    assert_nil Shaka::ThroughputStats.read(refreshed)['t0']
  end

  private

  def assert_metrics_layout(published)
    before, metrics = published.split("<details>\n<summary>🤙 Shaka details</summary>", 2)
    refute_nil metrics, 'one disclosure should group Shaka metadata'
    assert_includes before, '**Estimated token costs:** UNKNOWN'
    assert_includes before, '<summary>Capture limits</summary>'
    ['Execution details', 'Skills used', 'Usage and cost', 'Timings', 'Shaka settings'].each do |title|
      assert_includes metrics, "<summary>#{title}"
    end
  end

  # This machine logged a review of the pull request's commit.
  def steps_env(dir)
    log = File.join(dir, 'calls.jsonl')
    review = { 'at' => '2026-10-18T08:20:00Z', 'command' => 'review run', 'head' => HEAD, 'provider' => 'openai',
               'exit' => 0, 'duration_ms' => 58_000 }
    File.write(log, "#{JSON.generate(review)}\n")
    commit = { 'oid' => HEAD, 'committedDate' => '2026-10-18T07:50:00Z', 'tree' => { 'oid' => 'b' * 40 } }
    { 'SHAKA_CALL_LOG' => log, 'PR_COMMITS' => JSON.generate([{ 'commit' => commit }]),
      'EXISTING_BODY' => carried_body }
  end

  # An earlier update, from another session, recorded a validation run.
  def carried_body
    step = { 'id' => 'c' * 16, 'command' => 'evidence run', 'check' => 'validate', 'at' => '2026-10-18T08:05:00Z',
             'duration_ms' => 805_000, 'exit' => 0, 'machine' => 'm1' }
    "<!-- shaka:begin -->\n#{Shaka::TimelineSteps.hidden([step])}\n<!-- shaka:end -->\n"
  end
end

# The CLI reads the running session's transcript and passes its totals to publication.
class CliDescriptionAgentTimeTest < Minitest::Test
  include CliDescriptionTimingsRun

  def test_description_publishes_the_running_sessions_agent_time
    @task_started_at = '2026-10-18T07:00:00Z'
    assert_includes publish_timings { |dir| session_env(dir) }, '**Agent time:** 10m working in 1 session'
  end

  def test_description_publishes_the_running_antigravity_sessions_agent_time
    @task_started_at = '2026-10-18T07:00:00Z'
    published = publish_timings { |dir| antigravity_session_env(dir) }
    assert_includes published, '**Agent time:** 10m working in 1 session'
    assert_equal(['Antigravity'], Shaka::AgentTime.read(published).map { |entry| entry['host'] })
    refute_match ANTIGRAVITY_REDACTED, published
  end

  def test_description_omits_fresh_timing_when_host_markers_are_mixed
    @task_started_at = '2026-10-18T07:00:00Z'
    published = publish_timings { |dir| session_env(dir).merge(antigravity_session_env(dir).compact) }
    assert_empty Shaka::AgentTime.read(published)
    refute_includes published, '**Agent time:**'
  end
end

# Runs the description with the fake GitHub that keeps a timings comment.
module CliTimingsCommentRun
  include CliDescriptionTimingsRun

  POSTED = 'https://github.com/owner/repo/pull/1#issuecomment-77'
  MARK = Shaka::TimingsComment::TIMINGS_MARK

  private

  def publish_with_comment(env = {})
    in_description_run do |dir, root|
      output, error, status = run_description(dir, root:, decisions: [], env: { 'TIMINGS_COMMENT' => '1' }.merge(env))
      assert_predicate status, :success?, error
      [File.read(File.join(dir, 'published.md')), written(dir), JSON.parse(output)]
    end
  end

  def attempt_with_comment(env, decisions: [])
    in_description_run do |dir, root|
      _output, _error, status = run_description(dir, root:, decisions:, env: { 'TIMINGS_COMMENT' => '1' }.merge(env))
      [status, written(dir)]
    end
  end

  def in_description_run
    with_repository do |root|
      commit(root)
      Dir.mktmpdir { |dir| yield dir, root }
    end
  end

  def written(dir)
    %w[timings-posted.md timings.md gh-log].to_h do |name|
      path = File.join(dir, name)
      [name, File.exist?(path) ? File.read(path) : nil]
    end
  end

  def own(id)
    { 'id' => id, 'html_url' => "https://github.com/owner/repo/pull/1#issuecomment-#{id}",
      'user' => { 'login' => 'agent' }, 'body' => "#{MARK}\n🤖 earlier" }
  end
end

# An update carries the earlier timings from the comment it edits, or from the description before they moved.
class CliDescriptionTimingsCarryTest < Minitest::Test
  include CliTimingsCommentRun

  EXISTING = 'https://github.com/owner/repo/pull/1#issuecomment-40'

  # The update carries the steps of the comment it edits, and any a description left inline kept from a failed edit.
  def test_a_later_update_carries_the_steps_its_comment_holds
    comment = own(40).merge('body' => "#{MARK}\n🤖 earlier\n\n#{Shaka::TimelineSteps.hidden([carried_step('d')])}")
    [["<!-- shaka:begin -->\n<!-- shaka:end -->\n", ['d' * 16]],
     [described(carried_step('c')), ['c' * 16, 'd' * 16]]].each do |body, ids|
      published, files, = publish_with_comment('PR_COMMENTS' => JSON.generate([comment]), 'EXISTING_BODY' => body)

      assert_linked(published)
      assert_equal ids, carried_ids(files['timings.md'])
    end
  end

  # A comment posted before the hidden lines moved carries none, so the description's are kept.
  def test_a_comment_without_the_hidden_lines_keeps_the_descriptions
    published, files, = publish_with_comment('PR_COMMENTS' => JSON.generate([own(40)]),
                                             'EXISTING_BODY' => described(carried_step('c')))

    assert_linked(published)
    assert_equal ['c' * 16], carried_ids(files['timings.md'])
  end

  private

  # The hidden lines live in the comment, and the timings report finds the link the description renders.
  def assert_linked(published)
    assert_includes published, "Read every timing in [the timings comment](#{EXISTING})."
    refute_includes published, '<!-- timeline-steps'
    assert_equal [['40']], published.scan(Shaka::TimingsReport::PullRow::LINKED)
  end

  def carried_step(letter)
    { 'id' => letter * 16, 'command' => 'evidence run', 'check' => 'validate', 'at' => '2026-10-18T08:05:00Z',
      'duration_ms' => 60_000, 'exit' => 0 }
  end

  def described(step) = "<!-- shaka:begin -->\n#{Shaka::TimelineSteps.hidden([step])}\n<!-- shaka:end -->\n"

  def carried_ids(text) = Shaka::TimelineSteps.from_text(text).first.map { it['id'] }
end

# The description links one timings comment that the helper posts once and edits on every later update.
class CliDescriptionTimingsCommentTest < Minitest::Test
  include CliTimingsCommentRun

  EXISTING = 'https://github.com/owner/repo/pull/1#issuecomment-40'

  def test_the_first_update_keeps_every_timing_and_posts_the_comment
    published, files, output = publish_with_comment

    assert_includes published, '**Totals:**'
    refute_includes published, '[Timings]('
    assert_operator files['timings-posted.md'], :start_with?, "#{MARK}\n"
    assert_equal 1, files['gh-log'].scan('/pulls/1", "--method", "PATCH"').size
    assert_equal({ 'id' => 77, 'html_url' => POSTED, 'posted' => true, 'linked' => false },
                 output['timings_comment'])
  end

  def test_later_updates_edit_the_oldest_own_comment_before_linking_it
    comments = [own(91), own(40), { 'id' => 12, 'user' => { 'login' => 'someone' }, 'body' => "#{MARK}\nNot ours" }]
    published, files, output = publish_with_comment('PR_COMMENTS' => JSON.generate(comments))

    assert_includes published, "[Timings](#{EXISTING})"
    assert_match(/^\*\*Time:\*\* .+\. Local checks .+\. Waiting on a person .+\. Agent \S+%\./, published)
    assert_includes published, '<!-- shaka:stats '
    assert_nil files['timings-posted.md']
    log = files['gh-log']
    assert_operator log.index('issues/comments/40", "--method", "PATCH"'), :<,
                    log.index('/pulls/1", "--method", "PATCH"')
    assert output.dig('timings_comment', 'linked')
  end

  def test_a_decisions_update_counts_its_new_wait_to_the_render
    in_description_run do |dir, root|
      env = { 'TIMINGS_COMMENT' => '1', 'PR_COMMENTS' => JSON.generate([own(40)]) }
      _output, error, status = run_description(dir, root:, decisions: true, env:)
      assert_predicate status, :success?, error
      line = File.read(File.join(dir, 'published.md'))[/^\*\*Time:\*\*.*?(?= \[Timings\])/]
      refute_includes line, '-'
      assert(line.scan(/(\d+)%/).flatten.map(&:to_i).all? { it <= 100 }, line)
    end
  end

  def test_the_first_comment_is_posted_after_the_labels_follow_the_description
    _status, files = attempt_with_comment({}, decisions: true)
    log = files['gh-log']

    assert_operator log.index('issues/1/labels", "--method", "POST"'), :<,
                    log.index('issues/1/comments", "--method", "POST"')
  end

  def test_a_merge_approval_label_set_during_the_update_still_refuses_it
    env = { 'PR_COMMENTS' => JSON.generate([own(40)]), 'LABEL_AFTER_EDIT' => 'awaiting-merge-approval' }
    status, files = attempt_with_comment(env, decisions: true)

    refute_predicate status, :success?
    assert files['timings.md'], 'the first guard passed, so the comment was edited'
    refute_includes files['gh-log'], 'repos/owner/repo/pulls/1", "--method", "PATCH'
  end

  def test_an_unrenderable_comment_posts_nothing
    published, files, = publish_with_comment('BROKEN_COMMENT_TABLES' => '1')

    assert_includes published, '**Totals:**'
    refute_includes published, '[Timings]('
    refute_includes published, '**Time:**'
    assert_nil files['timings-posted.md']
  end

  def test_an_unrenderable_edit_keeps_the_timings_inline
    env = { 'PR_COMMENTS' => JSON.generate([own(40)]), 'BROKEN_COMMENT_TABLES' => '1' }
    published, files, output = publish_with_comment(env)

    assert_includes published, '**Totals:**'
    refute_includes published, '[Timings]('
    assert_nil files['timings.md']
    assert_nil files['timings-posted.md']
    refute output.dig('timings_comment', 'linked')
  end

  def test_refused_and_invalid_updates_post_no_comment
    decided = "<!-- shaka:decisions -->\n## Decisions to make\n\n- Which base?\n"
    [[{ 'EXISTING_BODY' => decided }, false], [{ 'REFUSE_DESCRIPTION' => '1' }, []]].each do |env, decisions|
      status, files = attempt_with_comment(env, decisions:)
      refute_predicate status, :success?
      assert_nil files['timings-posted.md']
    end
    @summary = ''
    status, files = attempt_with_comment({ 'PR_COMMENTS' => JSON.generate([own(40)]) })
    refute_predicate status, :success?
    assert_nil files['timings.md'], 'invalid content leaves an existing comment alone'
  end

  def test_the_comment_is_updated_before_later_steps_can_fail
    env = { 'REFUSE_LABEL' => '1', 'PR_COMMENTS' => JSON.generate([own(40)]) }
    status, files = attempt_with_comment(env, decisions: true)

    refute_predicate status, :success?
    assert_operator files['timings.md'], :start_with?, "#{MARK}\n"
  end
end

# A description the write will refuse leaves the timings comment alone.
class CliDescriptionTimingsRefusalTest < Minitest::Test
  include CliTimingsCommentRun

  def test_a_malformed_managed_region_leaves_the_comment_alone
    body = "<!-- shaka:begin -->\nold\n<!-- shaka:begin -->\nmore\n<!-- shaka:end -->"
    status, files = attempt_with_comment({ 'EXISTING_BODY' => body, 'PR_COMMENTS' => JSON.generate([own(40)]) })

    refute_predicate status, :success?
    assert_nil files['timings.md']
    assert_nil files['timings-posted.md']
  end
end
