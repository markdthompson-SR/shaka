# frozen_string_literal: true

require_relative 'test_helper'
require 'shaka/local_review/cli'
require 'shaka/local_review/runner'
require_relative 'support/review_repo_fixture'

# Reviews through a stand-in `opencode` (support/fake_opencode.rb) that records how it was launched.
module OpencodeReviewFixture
  include GeminiReviewRepoFixture

  MODEL = 'anthropic/claude-opus-5-5'
  SESSION = 'ses_review1'

  private

  def fake_opencode(bin, events, exit_code: 0)
    File.write(File.join(bin, 'events.jsonl'), events.map { "#{JSON.generate(it)}\n" }.join)
    File.write(File.join(bin, 'exit_code'), exit_code.to_s)
    script = File.expand_path('support/fake_opencode.rb', __dir__)
    write_executable(bin, 'opencode', "#!/bin/sh\nFAKE_OPENCODE_DIR=#{bin} exec #{RbConfig.ruby} #{script} \"$@\"\n")
  end

  def text(message, body)
    { 'type' => 'text', 'sessionID' => SESSION, 'part' => { 'messageID' => message, 'text' => body } }
  end

  def review_events(head, model: MODEL, provider: 'anthropic', effort: 'high')
    footer = "REVIEWED #{head} BY opencode MODEL #{model} PROVIDER #{provider} EFFORT #{effort} FINDINGS 0"
    [{ 'type' => 'step_start', 'sessionID' => SESSION }, text('msg-1', 'Reading the diff first.'),
     { 'type' => 'tool_use', 'sessionID' => SESSION, 'part' => { 'tool' => 'read' } },
     text('msg-2', "No findings.\n"), text('msg-2', footer)]
  end

  def run_opencode_review(repo, env: {}, reviewer: "opencode/#{MODEL}", effort: 'high')
    args = [*COMMAND, 'review', 'run', '--root', repo[:root], '--base', repo[:base], '--head', repo[:head],
            '--reviewer', reviewer, '--criteria-ref', repo[:base], *(['--effort', effort] if effort)]
    output, error, status = Open3.capture3({ 'PATH' => "#{repo[:bin]}:#{ENV.fetch('PATH')}" }.merge(env), *args)
    [JSON.parse(output), error, status]
  end
end

class LocalReviewOpencodeTest < Minitest::Test
  include OpencodeReviewFixture

  # A caller's OpenCode session and config overrides must not reach the reviewer.
  INHERITED = { 'OPENCODE_SESSION_ID' => 'x', 'OPENCODE_CONFIG' => '/x.json', 'OPENCODE_CONFIG_DIR' => '/x' }.freeze

  def test_runs_isolated_with_reads_confined_to_the_commit_export
    with_gemini_repo do |repo|
      fake_opencode(repo[:bin], review_events(repo[:head]))
      trace = File.join(repo[:root], 'trace.json')
      result, error, status = run_opencode_review(repo, env: { 'REVIEW_TRACE' => trace, **INHERITED })
      assert_predicate status, :success?, error
      assert_completed(result, repo)
      assert_isolated(JSON.parse(File.read(trace)), repo)
    ensure
      cleanup_artifacts(result)
    end
  end

  def test_omitted_effort_launches_the_model_without_a_variant
    with_gemini_repo do |repo|
      fake_opencode(repo[:bin], review_events(repo[:head], effort: 'UNKNOWN'))
      trace = File.join(repo[:root], 'trace.json')
      result, error, status = run_opencode_review(repo, env: { 'REVIEW_TRACE' => trace }, effort: nil)
      assert_predicate status, :success?, error
      assert_equal MODEL, JSON.parse(File.read(trace)).fetch('args').last
    ensure
      cleanup_artifacts(result)
    end
  end

  def test_unrecognized_opencode_model_runs_under_fallback_provider
    model = 'opencode/big-pickle'
    with_gemini_repo do |repo|
      fake_opencode(repo[:bin], review_events(repo[:head], model:, provider: 'opencode', effort: 'UNKNOWN'))
      result, error, status = run_opencode_review(repo, reviewer: "opencode/#{model}", effort: nil)
      assert_predicate status, :success?, error
      assert_equal({ 'cli' => 'opencode', 'model' => model, 'provider' => 'opencode' }, result.fetch('reviewer'))
    ensure
      cleanup_artifacts(result)
    end
  end

  REFUSED = { 'opencode' => 'needs a model', 'opencode/big-pickle' => 'must be ROUTE/MODEL',
              'opencode/anthropic/' => 'must be ROUTE/MODEL', 'opencode//big-pickle' => 'must be ROUTE/MODEL',
              "opencode/#{MODEL}#high" => "must not contain '#'" }.freeze

  def test_a_malformed_opencode_value_stops_before_launch
    with_gemini_repo do |repo|
      fake_opencode(repo[:bin], [])
      trace = File.join(repo[:root], 'trace.json')
      REFUSED.each do |reviewer, reason|
        result, = run_opencode_review(repo, env: { 'REVIEW_TRACE' => trace }, reviewer:)
        assert_equal 'setup_failure', result.fetch('failure_stage'), reviewer
        assert_includes result.fetch('reason'), reason
      end
      refute_path_exists trace
    end
  end

  private

  def assert_completed(result, repo)
    assert_equal 'completed', result.fetch('status')
    assert_equal({ 'cli' => 'opencode', 'model' => MODEL, 'provider' => 'anthropic' }, result.fetch('reviewer'))
    assert_equal 600, result.fetch('timeout_seconds')
    assert_includes result.fetch('coverage'),
                    'export of the reviewed commit; a system-wide OpenCode config can widen them'
    report = File.read(result.fetch('report'))
    assert_match(/\ANo findings\.\nREVIEWED #{repo[:head]} BY opencode/, report)
    refute_includes report, 'Reading the diff first.'
    assert_equal ["session:#{SESSION}", nil], result.values_at('usage', 'usage_record')
  end

  def assert_isolated(invocation, repo)
    args = invocation.fetch('args')
    assert_equal ['run', '--standalone', '--format', 'json', '--model', "#{MODEL}#high"], args
    refute invocation.fetch('cwd').start_with?(repo[:root])
    assert_environment(invocation)
    assert_permissions(invocation.fetch('config').fetch('permission'))
    assert_equal %w[.gitignore AGENTS.md example.txt], invocation.fetch('files')
    assert_includes invocation.fetch('prompt'), 'limited to the export unless a system-wide OpenCode config widens'
  end

  def assert_environment(invocation)
    env = invocation.fetch('env')
    # The neutral directory is gone by now; macOS reports it with or without /private.
    assert_equal(*[invocation.fetch('cwd'), env.fetch('PWD')].map { it.delete_prefix('/private') })
    assert_equal 'true', env.fetch('OPENCODE_DISABLE_PROJECT_CONFIG')
    INHERITED.each_key { refute env.key?(it), it }
    refute_equal File.join(Dir.home, '.config'), env.fetch('XDG_CONFIG_HOME')
  end

  def assert_permissions(permission)
    assert_equal 'deny', permission.fetch('*')
    %w[read grep glob list].each { assert_equal 'allow', permission.fetch(it) }
    outside = permission.fetch('external_directory')
    assert_equal 'deny', outside.fetch('*')
    assert_equal(1, outside.count { |_, rule| rule == 'allow' })
  end
end

class LocalReviewOpencodeFailureTest < Minitest::Test
  include OpencodeReviewFixture

  def test_missing_opencode_is_confirmed_executable_missing
    with_gemini_repo do |repo|
      File.symlink(RbConfig.ruby, File.join(repo[:bin], 'ruby'))
      File.symlink(TEST_GIT, File.join(repo[:bin], 'git'))
      result, = run_opencode_review(repo, env: { 'PATH' => repo[:bin] })
      assert_equal 'executable_missing', result.fetch('failure_stage')
      assert_equal 'confirmed', result.fetch('skip_evidence')
    end
  end

  ERROR = { 'type' => 'error', 'sessionID' => OpencodeReviewFixture::SESSION,
            'error' => { 'type' => 'provider.no-route', 'message' => 'Model unavailable' } }.freeze

  def test_provider_errors_and_nonzero_exits_are_cli_failures
    with_gemini_repo do |repo|
      { 1 => 'opencode run exited 1', 0 => 'opencode run reported an error' }.each do |code, reason|
        fake_opencode(repo[:bin], [ERROR], exit_code: code)
        result, = run_opencode_review(repo)
        assert_cli_failure(result, reason)
      end
    end
  end

  # Doctor probes call the guard directly with an unresolved TMPDIR.
  def test_the_work_tree_guard_follows_symlinks
    Dir.mktmpdir do |base|
      FileUtils.mkdir_p([File.join(base, 'tree/.git'), File.join(base, 'tree/tmp')])
      File.symlink(File.join(base, 'tree/tmp'), link = File.join(base, 'link'))
      assert_raises(Shaka::Error) { Shaka::LocalReviewOpencode.work_tree!(link) }
    end
  end

  # OpenCode would read the enclosing work tree as its project, so the review refuses to start there.
  def test_a_temporary_directory_inside_a_git_work_tree_stops_before_launch
    with_gemini_repo do |repo|
      fake_opencode(repo[:bin], review_events(repo[:head]))
      Dir.mktmpdir('shaka-other-tree-') do |other|
        git!(other, 'init', '-q')
        tmp = linked_tmpdir(other, repo[:bin])
        result, = run_opencode_review(repo, env: { 'TMPDIR' => tmp, 'REVIEW_TRACE' => File.join(other, 'trace') })
        assert_refused_before_launch(result, File.join(other, 'trace'))
      end
    end
  end

  # A final message that only called a tool must not let an earlier message's text stand as the review.
  # OpenCode can replay an earlier message's part late; the highest message ID still names the last message.
  def test_a_late_part_from_an_earlier_message_does_not_become_the_report
    late = text('msg-1', 'Late replay.')
    with_gemini_repo do |repo|
      fake_opencode(repo[:bin], [*review_events(repo[:head]), late])
      result, error, status = run_opencode_review(repo)
      assert_predicate status, :success?, error
      refute_includes File.read(result.fetch('report')), 'Late replay.'
    ensure
      cleanup_artifacts(result)
    end
  end

  def test_a_non_string_message_id_is_ignored
    odd = { 'type' => 'step_start', 'part' => { 'messageID' => 7 } }
    with_gemini_repo do |repo|
      fake_opencode(repo[:bin], [*review_events(repo[:head]), odd])
      result, error, status = run_opencode_review(repo)
      assert_predicate status, :success?, error
    ensure
      cleanup_artifacts(result)
    end
  end

  def test_no_review_text_is_a_report_validation_failure
    tool_only = { 'type' => 'tool_use', 'part' => { 'messageID' => 'msg-2', 'tool' => 'read' } }
    with_gemini_repo do |repo|
      fake_opencode(repo[:bin], [*review_events(repo[:head]).first(2), tool_only])
      result, = run_opencode_review(repo)
      assert_equal 'report_validation', result.fetch('failure_stage')
      assert_equal 'opencode run returned no review', result.fetch('reason')
      cleanup_artifacts(result)
    end
  end

  private

  # A symlink outside the work tree must not hide it from the check.
  def linked_tmpdir(tree, outside)
    FileUtils.mkdir_p(File.join(tree, 'tmp'))
    File.join(outside, 'tmp-link').tap { File.symlink(File.join(tree, 'tmp'), it) }
  end

  def assert_refused_before_launch(result, trace)
    assert_includes result.fetch('reason'), 'inside the Git work tree'
    refute result.fetch('attempted')
    refute_path_exists trace
  end

  def assert_cli_failure(result, reason)
    assert_equal 'cli_failure', result.fetch('failure_stage')
    assert_equal 'requires_cause_review', result.fetch('skip_evidence')
    assert_equal reason, result.fetch('reason')
  ensure
    File.unlink(result['diagnostic_path']) if result&.dig('diagnostic_path')
  end
end
