# frozen_string_literal: true

require_relative 'test_helper'
require 'fileutils'
require 'json'
require 'open3'
require 'rbconfig'
require 'tmpdir'
require 'shaka/local_review/cli'
require 'shaka/local_review/runner'
require 'shaka/opening_check'
require_relative 'support/review_repo_fixture'

module GeminiReviewCliFixture
  include GeminiReviewRepoFixture

  private

  def fake_agy(bin, head, **options)
    payload = agy_payload(head, options)
    script = agy_script(payload, exit_code: options.fetch(:exit_code, 0), stderr: options[:stderr])
    write_executable(bin, 'agy', script)
  end

  def agy_payload(head, options)
    effort = options.fetch(:effort, 'medium')
    default_response = "no findings\nREVIEWED #{head} BY google/gemini EFFORT #{effort} FINDINGS 0"
    { 'conversation_id' => options.fetch(:conversation_id, CONVERSATION),
      'status' => options.fetch(:status, 'SUCCESS'), 'response' => options.fetch(:response, default_response),
      'duration_seconds' => 2.5, 'num_turns' => 1, 'usage' => options.fetch(:usage, USAGE),
      'model' => options[:model], 'timestamp' => options[:timestamp], 'error' => options[:error] }.compact
  end

  def agy_script(payload, exit_code:, stderr:)
    <<~RUBY
      #!#{RbConfig.ruby}
      require 'json'
      prompt = STDIN.read
      if ENV['REVIEW_TRACE']
        settings = JSON.parse(ARGV.fetch(ARGV.index('--settings') + 1))
        export = Array(settings.dig('permissions', 'allow')).first&.match(/\\((.+)\\/\\*\\*\\)\\z/)&.[](1)
        files = export && Dir.exist?(export) ? Dir.glob('**/*', File::FNM_DOTMATCH, base: export).reject { |p| File.basename(p) == '.' }.sort : []
        File.write(ENV.fetch('REVIEW_TRACE'), JSON.generate(
          args: ARGV, prompt: prompt, cwd: Dir.pwd, settings: settings, export: export, files: files,
          env: ENV.slice('ANTIGRAVITY_CONVERSATION_ID')
        ))
      end
      warn #{stderr.inspect} if #{!stderr.nil?}
      puts #{JSON.generate(payload).inspect}
      exit #{exit_code}
    RUBY
  end

  def write_cli_transcript(home, models:, created_at: '2026-11-28T12:00:00Z')
    path = File.join(home, '.gemini', 'antigravity-cli', 'brain', CONVERSATION, '.system_generated', 'logs',
                     'transcript.jsonl')
    FileUtils.mkdir_p(File.dirname(path))
    steps = models.each_with_index.map { |model, index| transcript_step(index + 1, model, created_at) }
    lines = [transcript_user_step(created_at), *steps]
    File.write(path, "#{lines.map { |line| JSON.generate(line) }.join("\n")}\n")
    path
  end

  def transcript_user_step(created_at)
    { step_index: 0, type: 'USER_INPUT', status: 'DONE', created_at:, content: 'SECRET_PROMPT' }
  end

  def transcript_step(index, model, created_at)
    { step_index: index, type: 'PLANNER_RESPONSE', status: 'DONE', created_at:, model:,
      input_tokens: 10_000, cache_read_tokens: 4_000, output_tokens: 500, content: 'SECRET_RESPONSE' }
  end
end

module GeminiIsolationAssertions
  private

  def assert_gemini_isolation(invocation, repo)
    assert_gemini_flags(invocation.fetch('args'))
    assert_gemini_boundary(invocation, repo)
    assert_gemini_permissions(invocation.fetch('settings'))
  end

  def assert_gemini_flags(args)
    %w[--sandbox --disable-slash-commands].each { |flag| assert_includes args, flag }
    assert_equal 'text', args.fetch(args.index('--input-format') + 1)
    assert_equal 'json', args.fetch(args.index('--output-format') + 1)
    %w[--add-dir --mode].each { |flag| refute_includes args, flag }
  end

  def assert_gemini_boundary(invocation, repo)
    assert_gemini_paths(invocation.fetch('cwd'), invocation.fetch('export'), repo[:root])
    refute invocation.fetch('env').key?('ANTIGRAVITY_CONVERSATION_ID')
    assert_equal %w[.gitignore AGENTS.md example.txt], invocation.fetch('files')
    assert_includes invocation.fetch('prompt'), 'Restricted Gemini cannot run Git or shell commands'
    assert_includes invocation.fetch('prompt'), repo[:head]
  end

  def assert_gemini_paths(cwd, export, root)
    refute cwd.start_with?(root)
    refute cwd == export || cwd.start_with?("#{export}/")
    refute_path_exists export
  end

  def assert_gemini_permissions(settings)
    assert_equal 'request-review', settings.fetch('toolPermission')
    deny = settings.dig('permissions', 'deny')
    %w[command(*) write_file(*) mcp(*) call_mcp_tool(*) read_url(*) execute_url(*) download_url(*)].each do |rule|
      assert_includes deny, rule
    end
  end
end

class LocalReviewGeminiTest < Minitest::Test
  include GeminiReviewCliFixture
  include GeminiIsolationAssertions

  def test_gemini_runs_isolated_with_commit_export_and_prices_transcript_usage
    with_gemini_repo do |repo|
      Dir.mktmpdir('shaka-gemini-home-') { |home| run_and_assert_isolated(repo, home) }
    end
  end

  def test_gemini_captures_direct_model_and_independent_call_scope
    with_gemini_repo do |repo|
      Dir.mktmpdir('shaka-gemini-home-') { |home| run_and_assert_direct_model(repo, home) }
    end
  end

  def test_multi_model_transcript_records_shared_attribution_without_pricing
    with_gemini_repo do |repo|
      Dir.mktmpdir('shaka-gemini-home-') do |home|
        write_cli_transcript(home, models: %w[gemini-4-argon-medium gemini-4-neon-medium])
        [{}, { model: 'gemini-4-argon-medium' }].each { |agy| assert_shared_unpriced(repo, home, agy) }
      end
    end
  end

  def test_omitted_effort_skips_flag_and_invalid_effort_stops_before_launch
    with_gemini_repo do |repo|
      trace = File.join(repo[:root], 'trace.json')
      result = run_ok_review(repo, env: { 'REVIEW_TRACE' => trace }, agy: { effort: 'UNKNOWN' }, effort: nil)
      refute_includes JSON.parse(File.read(trace)).fetch('args'), '--effort'
      assert_invalid_effort_blocked(repo, trace)
    ensure
      cleanup_artifacts(result)
    end
  end

  private

  def run_and_assert_isolated(repo, home)
    write_cli_transcript(home, models: ['gemini-4-neon-medium'])
    File.write(File.join(repo[:root], 'untracked.txt'), "do not export\n")
    trace = File.join(repo[:root], 'trace.json')
    env = { 'HOME' => home, 'REVIEW_TRACE' => trace, 'ANTIGRAVITY_CONVERSATION_ID' => 'parent-id' }
    result = run_ok_review(repo, env:, model: 'gemini-4-neon')
    assert_completed_gemini(result, repo, trace)
  ensure
    cleanup_artifacts(result)
  end

  def run_and_assert_direct_model(repo, home)
    agy = { model: 'gemini-4-argon', timestamp: '2026-11-28T12:00:00Z' }
    result = run_ok_review(repo, env: { 'HOME' => home }, agy:)
    assert_direct_model_result(result)
  ensure
    cleanup_artifacts(result)
  end

  def assert_shared_unpriced(repo, home, agy)
    result = run_ok_review(repo, env: { 'HOME' => home }, agy:)
    assert_equal 'shared: gemini-4-argon-medium, gemini-4-neon-medium', result.fetch('model')
    assert_equal 'UNKNOWN', result.dig('usage_record', 'columns', 0, 'usd')
  ensure
    cleanup_artifacts(result)
  end

  def run_ok_review(repo, env: {}, agy: {}, **)
    fake_agy(repo[:bin], repo[:head], **agy)
    output, error, status = run_gemini_review(repo, env:, **)
    assert_predicate status, :success?, error
    JSON.parse(output)
  end

  def assert_direct_model_result(result)
    assert_equal 'gemini-4-argon', result.fetch('model')
    saved = JSON.parse(File.read(result.fetch('usage')))
    assert_equal 'independent_call', saved.fetch('shaka_usage_scope')
    refute saved.key?('response')
    assert_equal '$0.025400', result.dig('usage_record', 'columns', 0, 'usd')
  end

  def assert_invalid_effort_blocked(repo, trace)
    File.unlink(trace)
    bad_out, _bad_err, bad_status = run_gemini_review(repo, env: { 'REVIEW_TRACE' => trace }, effort: 'turbo')
    refute_predicate bad_status, :success?
    assert_equal 'setup_failure', JSON.parse(bad_out).fetch('failure_stage')
    refute_path_exists trace
  end

  def assert_completed_gemini(result, repo, trace)
    assert_equal 'completed', result.fetch('status')
    assert_equal({ 'cli' => 'agy', 'provider' => 'google' }, result.fetch('reviewer'))
    assert_equal 'gemini-4-neon-medium', result.fetch('model')
    assert_equal 'gemini-4-neon', result.fetch('requested_model')
    assert_equal 600, result.fetch('timeout_seconds')
    assert_match(/export of the reviewed commit.*not confined to the export/, result.fetch('coverage'))
    assert_priced_neon(result)
    assert_gemini_isolation(JSON.parse(File.read(trace)), repo)
  end

  def assert_priced_neon(result)
    column = result.dig('usage_record', 'columns', 0)
    assert_equal 'google', column.fetch('provider')
    assert_equal 'gemini-4-neon-medium', column.fetch('model')
    assert_equal '$0.038100', column.fetch('usd')
  end
end

class LocalReviewGeminiFailureTest < Minitest::Test
  include GeminiReviewCliFixture

  def test_missing_agy_is_confirmed_executable_missing
    with_gemini_repo do |repo|
      link_basic_tools(repo[:bin])
      output, _error, status = run_gemini_review(repo, env: { 'PATH' => repo[:bin] })
      refute_predicate status, :success?
      assert_missing_agy(JSON.parse(output))
    end
  end

  def test_nonzero_exit_and_error_json_classify_as_cli_failure_with_outside_diagnostics
    with_gemini_repo do |repo|
      assert_agy_cli_failure(repo, { status: 'ERROR', error: 'auth', exit_code: 1, stderr: 'bad' }, 'agy -p exited 1')
      assert_agy_cli_failure(repo, { status: 'ERROR', error: 'denied', exit_code: 0 }, 'agy -p reported an error')
      assert_agy_cli_failure(repo, { status: nil, exit_code: 0 }, 'agy -p reported an error')
    end
  end

  def test_malformed_non_object_and_empty_response_classify_as_report_validation
    with_gemini_repo do |repo|
      [['not json', 'agy -p returned malformed JSON'], ['[]', 'agy -p returned non-object JSON'],
       [JSON.generate(status: 'SUCCESS', response: '  '), 'agy -p returned no review']].each do |stdout, reason|
        assert_agy_report_failure(repo, stdout, reason)
      end
    end
  end

  def test_timeout_classifies_as_cli_failure
    with_gemini_repo do |repo|
      write_executable(repo[:bin], 'agy', "#!/bin/sh\nsleep 5\n")
      output, _error, status = run_gemini_review(repo, timeout_seconds: 1)
      refute_predicate status, :success?
      result = JSON.parse(output)
      assert_equal 'cli_failure', result.fetch('failure_stage')
      assert_includes result.fetch('reason'), 'agy -p timed out after 1s'
    ensure
      cleanup_artifacts(result)
    end
  end

  private

  def link_basic_tools(bin)
    File.symlink(RbConfig.ruby, File.join(bin, 'ruby'))
    File.symlink(TEST_GIT, File.join(bin, 'git'))
  end

  def assert_missing_agy(result)
    assert_equal 'executable_missing', result.fetch('failure_stage')
    assert_equal 'confirmed', result.fetch('skip_evidence')
    refute result.fetch('attempted')
    assert_includes result.fetch('reason'), 'agy is not on PATH'
  end

  def assert_agy_cli_failure(repo, agy, reason)
    fake_agy(repo[:bin], repo[:head], **agy)
    output, _error, status = run_gemini_review(repo)
    refute_predicate status, :success?
    result = JSON.parse(output)
    assert_cli_failure(result, repo[:root], reason)
  ensure
    cleanup_artifacts(result)
  end

  def assert_agy_report_failure(repo, stdout, expected_reason)
    write_executable(repo[:bin], 'agy', "#!/bin/sh\nprintf '%s\\n' #{stdout.inspect}\n")
    output, _error, status = run_gemini_review(repo)
    refute_predicate status, :success?
    result = JSON.parse(output)
    assert_report_failure(result, repo[:root], expected_reason)
  ensure
    cleanup_artifacts(result)
  end

  def assert_report_failure(result, root, reason)
    assert_equal 'report_validation', result.fetch('failure_stage')
    assert_equal 'not_eligible', result.fetch('skip_evidence')
    assert_includes result.fetch('reason'), reason
    refute result.fetch('diagnostic_path').start_with?(root)
  end

  def assert_cli_failure(result, root, reason)
    assert_equal 'cli_failure', result.fetch('failure_stage')
    assert_equal 'requires_cause_review', result.fetch('skip_evidence')
    assert result.fetch('attempted')
    assert_includes result.fetch('reason'), reason
    assert File.file?(result.fetch('diagnostic_path'))
    refute result.fetch('diagnostic_path').start_with?(root)
  end
end

class LocalReviewGeminiOpeningCheckTest < Minitest::Test
  include GeminiReviewCliFixture

  def test_opening_check_rejects_unsupported_gemini_effort_before_launch
    with_gemini_repo do |repo|
      trace = File.join(repo[:root], 'trace.json')
      write_opening_agy(repo[:bin], trace)
      with_prepended_path(repo[:bin]) { assert_gemini_opening_efforts(repo[:root], trace) }
    end
  end

  private

  def write_opening_agy(bin, trace)
    parse = { sentences: [{ character: 'Reviewers', reader_facing: true, character_can_act: true, action: 'get',
                            object: 'Gemini reviews', hidden_actions: [], internal_terms: [] }] }
    payload = { conversation_id: CONVERSATION, status: 'SUCCESS', response: JSON.generate(parse), usage: USAGE }
    write_executable(bin, 'agy', "#!#{RbConfig.ruby}\nFile.write(#{trace.inspect}, ARGV.join(' '))\n" \
                                 "puts #{JSON.generate(payload).inspect}\n")
  end

  def with_prepended_path(bin)
    original = ENV.fetch('PATH', nil)
    ENV['PATH'] = "#{bin}:#{original}"
    yield
  ensure
    ENV['PATH'] = original
  end

  def assert_gemini_opening_efforts(root, trace)
    bad = opening_check(root, 'turbo')
    assert_equal 'not_checked', bad.fetch('status')
    assert_includes bad.fetch('reason'), 'not one of'
    refute_path_exists trace
    assert_equal 'passed', opening_check(root, 'low').fetch('status')
    assert_path_exists trace
  end

  def opening_check(root, effort)
    Shaka::OpeningCheck.new(summary: 'Reviewers can now run Gemini locally.', candidate_root: root,
                            reviewer: 'google/gemini', effort:, cache_dir: File.join(root, '.cache')).call
  end
end

class LocalReviewGeminiTranscriptFallbackTest < Minitest::Test
  include GeminiReviewCliFixture

  def test_custom_app_data_dir_transcript_supplies_priced_model
    with_gemini_repo do |repo|
      Dir.mktmpdir('shaka-gemini-data-') { |app_dir| assert_app_dir_pricing(repo, app_dir) }
    end
  end

  def assert_app_dir_pricing(repo, app_dir)
    write_app_transcript(app_dir, [transcript_user_step('2026-11-28T12:00:00Z'),
                                   transcript_step(1, 'gemini-4-neon-medium', '2026-11-28T12:00:00Z')])
    result = run_with_app_dir(repo, app_dir)
    assert_equal 'gemini-4-neon-medium', result.fetch('model')
    assert_equal '$0.038100', result.dig('usage_record', 'columns', 0, 'usd')
  ensure
    cleanup_artifacts(result)
  end

  def test_incomplete_or_partially_unreadable_transcript_withholds_single_model_pricing
    with_gemini_repo do |repo|
      [
        [transcript_user_step('2026-11-28T12:00:00Z'),
         transcript_step(1, 'gemini-4-neon-medium', '2026-11-28T12:00:00Z'), 'not-json'],
        [transcript_user_step('2026-11-28T12:00:00Z'),
         transcript_step(1, 'gemini-4-neon-medium', '2026-11-28T12:00:00Z'),
         transcript_step(2, nil, '2026-11-28T12:00:01Z').compact]
      ].each { |records| assert_unpriced_transcript(repo, records) }
    end
  end

  private

  def assert_unpriced_transcript(repo, records)
    Dir.mktmpdir('shaka-gemini-bad-') do |app_dir|
      write_app_transcript(app_dir, records)
      result = run_with_app_dir(repo, app_dir)
      refute result.key?('model')
      assert_equal 'UNKNOWN', result.dig('usage_record', 'columns', 0, 'usd')
    ensure
      cleanup_artifacts(result)
    end
  end

  def run_with_app_dir(repo, app_dir)
    fake_agy(repo[:bin], repo[:head])
    output, error, status = run_gemini_review(repo, env: { 'HOME' => app_dir, 'ANTIGRAVITY_APP_DATA_DIR' => app_dir })
    assert_predicate status, :success?, error
    JSON.parse(output)
  end

  def write_app_transcript(app_dir, records)
    path = File.join(app_dir, 'brain', CONVERSATION, '.system_generated', 'logs', 'transcript.jsonl')
    FileUtils.mkdir_p(File.dirname(path))
    lines = records.map { |entry| entry.is_a?(String) ? entry : JSON.generate(entry) }
    File.write(path, "#{lines.join("\n")}\n")
  end
end
