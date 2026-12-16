# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'doctor_helper'
require 'shaka/hosts/codex_wake'
require 'shaka/hosts/t3_code'
require 'shaka/publication/wip_details'
require 'shaka/task_start'

module T3CodeFixture
  UUID = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
  DELEGATE = "thread:delegated-task:#{UUID}".freeze
  OUTER = { 'T3CODE_DESKTOP_HOST_SCOPE' => 'desktop', 'T3CODE_CLI_PATH' => '/example/t3code' }.freeze
  PROVIDERS = {
    'antigravity' => ['Antigravity', { 'ANTIGRAVITY_CONVERSATION_ID' => UUID, 'ANTIGRAVITY_CSRF_TOKEN' => '',
                                       'T3_ACP_MCP_ENDPOINT' => 'http://localhost:12345', 'T3CODE_THREAD_ID' => UUID }],
    'codex' => ['Codex', { 'CODEX_THREAD_ID' => UUID, 'T3CODE_THREAD_ID' => DELEGATE }],
    'claude-code' => ['Claude Code', { 'CLAUDE_CODE_SESSION_ID' => UUID, 'T3CODE_THREAD_ID' => DELEGATE }],
    'cursor' => ['Cursor', { 'CURSOR_CONVERSATION_ID' => 'c' * 42 }]
  }.freeze
end

class T3CodeHostTest < Minitest::Test
  include T3CodeFixture

  def test_each_outer_marker_can_identify_t3_code_independently
    assert_equal Shaka::T3Code::MARKERS, Shaka::WipSession::T3_MARKERS
    markers = OUTER.merge('T3_ACP_MCP_ENDPOINT' => 'http://localhost:12345', 'T3CODE_THREAD_ID' => DELEGATE)
    markers.each { |key, value| assert Shaka::T3Code.active?(key => value), key }
    refute Shaka::T3Code.active?(markers.transform_values { '' })
    refute Shaka::T3Code.active?('__CFBundleIdentifier' => 'com.t3tools.t3code', 'CODEX_THREAD_ID' => UUID)
  end
end

class T3CodeWipTest < Minitest::Test
  include T3CodeFixture

  def test_only_the_outer_label_is_available_for_each_provider
    PROVIDERS.each_value do |label, markers|
      environment = OUTER.merge(markers)
      fields = session('T3 Code', environment).dispositions
      assert_equal %w[available unavailable], fields.values_at('host', 'thread'), label
      [label, "T3 Code (#{label})", "T3 Code #{label}"].each do |host|
        assert_raises(Shaka::Error) { session(host, environment).dispositions }
      end
    end
  end

  def test_t3_code_links_are_unavailable_even_when_the_same_owner_published_a_codex_link_before
    previous = { 'owner' => 'UNKNOWN · Codex · k7q2', 'thread' => "codex://threads/#{UUID}" }
    assert_equal 'unavailable', session('T3 Code', codex_env, previous:).dispositions.fetch('thread')

    [previous.fetch('thread'), "t3-thread://v2/local/#{UUID}", "conversation://#{UUID}"].each do |link|
      error = assert_raises(Shaka::Error) { session('T3 Code', codex_env, thread: link).dispositions }
      assert_includes error.message, 'Publish UNKNOWN'
      refute_includes error.message, UUID
    end
  end

  def test_t3_antigravity_titles_preserve_punctuation_in_the_copy_block
    environment = OUTER.merge(PROVIDERS.fetch('antigravity').last)
    fields = Shaka::WipDetails::FIELDS.keys.to_h { |field| [field, 'UNKNOWN'] }
    fields['owner'] = 'UNKNOWN · T3 Code · k7q2'
    fields['task'] = 'SHAKA · Preserve this title'
    details = Shaka::WipDetails.new(fields, session: { environment: })

    assert_equal 'SHAKA · Preserve this title', details.chat_name
    assert_equal 'T3 Code', details.host
    assert_nil details.chat_link
  end

  def test_wip_session_works_during_mixed_revision_preview_without_t3_code_constant
    t3_code = Shaka.send(:remove_const, :T3Code)
    fields = session('T3 Code', codex_env).dispositions
    assert_equal %w[available unavailable], fields.values_at('host', 'thread')
    assert_equal 'available', session('Codex', { 'CODEX_THREAD_ID' => UUID }, thread: "codex://threads/#{UUID}")
      .dispositions.fetch('host')
  ensure
    Shaka.const_set(:T3Code, t3_code) if t3_code
  end

  private

  def session(host, environment, thread: 'UNKNOWN', previous: {})
    Shaka::WipSession.new("UNKNOWN · #{host} · k7q2", thread, { environment:, previous: })
  end

  def codex_env = OUTER.merge(PROVIDERS.fetch('codex').last)
end

class T3CodeStartCliTest < Minitest::Test
  include T3CodeFixture

  FAKE_START_GH = <<~RUBY
    require 'json'
    raw = STDIN.read
    request = raw.strip.empty? ? {} : JSON.parse(raw)
    writes_path = File.join(ENV.fetch('HOME'), 'writes.json')
    writes = File.file?(writes_path) ? JSON.parse(File.read(writes_path)) : []
    case ARGV[1]
    when 'repos/owner/repo/issues/42' then puts JSON.generate('number' => 42, 'title' => 'Task')
    when 'user' then puts JSON.generate('login' => 'author')
    when 'markdown' then puts JSON.generate('<table></table>' * 10)
    when %r{\\Arepos/owner/repo/issues/42/comments}
      if ARGV.include?('POST')
        writes << { 'method' => 'POST', 'body' => request.fetch('body') }
        File.write(writes_path, JSON.generate(writes))
        puts JSON.generate(request.merge('id' => 9))
      else
        comments = writes.empty? ? [] : [{ 'id' => 9, 'user' => { 'login' => 'author' }, 'body' => writes.last.fetch('body') }]
        puts JSON.generate(comments)
      end
    when 'repos/owner/repo/issues/comments/9'
      writes << { 'method' => 'PATCH', 'body' => request.fetch('body') }
      File.write(writes_path, JSON.generate(writes))
      puts JSON.generate(request.merge('id' => 9))
    else abort "unexpected gh request: \#{ARGV.inspect}"
    end
  RUBY

  def test_issue_start_enforces_unknown_chat_link_in_t3_code_before_github
    content = start_content("t3-thread://v2/local/#{UUID}")
    error = assert_raises(Shaka::Error) { Shaka::TaskStart.compose(content, environment: codex_env) }
    assert_includes error.message, 'Publish UNKNOWN'

    Dir.mktmpdir do |dir|
      _out, err, status = run_start_cli(dir, content, codex_env.merge('SHAKA_MACHINE_ALIAS' => 'm5'))
      refute_predicate status, :success?
      assert_includes err, 'Publish UNKNOWN'
      refute_path_exists File.join(dir, 'writes.json')
    end
  end

  def test_t3_issue_start_refuses_an_inner_host_even_without_a_link
    content = start_content('UNKNOWN', owner: 'UNKNOWN · Claude Code · k7q2')
    env = OUTER.merge(PROVIDERS.fetch('claude-code').last)
    assert_raises(Shaka::Error) { Shaka::TaskStart.compose(content, environment: env) }
  end

  def test_t3_issue_start_allows_omitted_alias_and_retries_in_place
    env = codex_env.merge('SHAKA_MACHINE_ALIAS' => 'm5')
    Dir.mktmpdir do |dir|
      writes = run_start_twice(dir, start_content('UNKNOWN'), env)
      assert_equal %w[POST PATCH], write_methods(writes)
      assert_includes writes.last.fetch('body'), '| Chat link | UNKNOWN |'
      assert_includes writes.last.fetch('body'), 'Resumed.'
    end
  end

  def test_standalone_codex_issue_start_still_allows_unknown_chat_link
    content = start_content('UNKNOWN', owner: 'UNKNOWN · Codex · k7q2')
    assert_includes Shaka::TaskStart.compose(content), '| Chat link | UNKNOWN |'

    Dir.mktmpdir do |dir|
      writes = run_start_once(dir, content, 'CODEX_THREAD_ID' => UUID, 'SHAKA_MACHINE_ALIAS' => 'm5')
      assert_equal ['POST'], write_methods(writes)
      assert_includes writes.first.fetch('body'), '| Chat link | UNKNOWN |'
    end
  end

  private

  def run_start_once(dir, content, env)
    _out, err, status = run_start_cli(dir, content, env)
    assert_predicate status, :success?, err
    JSON.parse(File.read(File.join(dir, 'writes.json')))
  end

  def run_start_twice(dir, content, env)
    run_start_once(dir, content, env)
    run_start_once(dir, content.merge('summary' => 'Resumed.'), env)
  end

  def write_methods(writes) = writes.map { |entry| entry.fetch('method') }

  def start_content(thread, owner: 'UNKNOWN · T3 Code · k7q2')
    wip = Shaka::WipDetails::FIELDS.keys.to_h { |field| [field, 'UNKNOWN'] }
                                   .merge('owner' => owner, 'thread' => thread)
    { 'identity' => { 'agent' => 'Codex' }, 'summary' => 'Started work.', 'wip' => wip }
  end

  def run_start_cli(dir, content, environment)
    write_fake_start_gh(dir)
    path = File.join(dir, 'start.json')
    File.write(path, JSON.generate(content))
    env = SESSION_ENV_CLEARED.merge(environment, 'HOME' => dir, 'PATH' => "#{dir}:#{ENV.fetch('PATH')}")
    Open3.capture3(env, *SHAKA_COMMAND, 'start', 'owner/repo', '42',
                   '--root', File.expand_path('..', __dir__), '--ref', 'HEAD', '--content-file', path)
  end

  def write_fake_start_gh(dir)
    gh = File.join(dir, 'gh')
    return if File.exist?(gh)

    File.write(gh, "#!#{RbConfig.ruby}\n#{FAKE_START_GH}")
    FileUtils.chmod(0o755, gh)
  end

  def codex_env = OUTER.merge(PROVIDERS.fetch('codex').last)
end

class T3CodeHandoffTest < Minitest::Test
  include T3CodeFixture

  def test_codex_in_t3_still_requires_native_codex_wake_evidence_for_woken_by
    environment = OUTER.merge(PROVIDERS.fetch('codex').last)
    error = assert_raises(Shaka::Error) do
      Shaka::CodexWake.check({ woken_by: 'T3 Code watch_pull_request' }, 'owner/repo', 42, environment:)
    end
    assert_includes error.message, '--codex-wake'
  end

  def test_shaka_work_clears_t3_markers_for_standalone_launches
    %w[codex antigravity opencode].each do |host|
      Dir.mktmpdir do |directory|
        capture = run_work_from_t3(directory, host:)
        assert_equal Shaka::T3Code::MARKERS.to_h { |key| [key, nil] }, capture.slice(*Shaka::T3Code::MARKERS), host
        assert_equal 'true', capture['OPENCODE_DISABLE_PROJECT_CONFIG'] if host == 'opencode'
      end
    end
  end

  private

  def run_work_from_t3(directory, host:)
    target, bin, capture = prepare_work_fixture(directory)
    env = OUTER.merge('T3CODE_THREAD_ID' => DELEGATE, 'T3_ACP_MCP_ENDPOINT' => 'http://localhost:12345',
                      'PATH' => "#{bin}:#{ENV.fetch('PATH')}", 'CAPTURE' => capture)
    _out, err, status = Open3.capture3(env, *SHAKA_COMMAND, 'work', '--host', host, '--repo', target, 'Fix it')
    assert_predicate status, :success?, err
    JSON.parse(File.read(capture))
  end

  def prepare_work_fixture(directory)
    target = File.join(directory, 'repo')
    bin = File.join(directory, 'bin')
    FileUtils.mkdir_p([target, bin])
    Open3.capture3(TEST_GIT, 'init', '--quiet', target)
    %w[codex agy opencode].each { |binary| write_fake_launcher(File.join(bin, binary)) }
    [target, bin, File.join(directory, 'env.json')]
  end

  def write_fake_launcher(path)
    File.write(path, <<~RUBY)
      #!/usr/bin/env ruby
      require 'json'
      keys = %w[T3CODE_THREAD_ID T3CODE_DESKTOP_HOST_SCOPE T3CODE_CLI_PATH T3_ACP_MCP_ENDPOINT OPENCODE_DISABLE_PROJECT_CONFIG]
      File.write(ENV.fetch('CAPTURE'), JSON.generate(keys.to_h { |k| [k, ENV[k]] }))
    RUBY
    FileUtils.chmod(0o755, path)
  end
end

class T3CodeDoctorTest < Minitest::Test
  include DoctorHelper
  include T3CodeFixture

  def test_reports_outer_host_and_checks_inner_usage_for_each_provider
    PROVIDERS.each do |host, (_, markers)|
      report = detected_report(markers)

      assert_includes report, "host #{host} (detected) · T3 Code · root"
      assert_includes report, "1 openable #{host} source(s)"
    end
  end

  def test_standalone_context_keeps_its_original_shape
    report, = doctor(host: 'codex', environment: { 'CODEX_THREAD_ID' => UUID })

    assert_includes report, 'host codex · root'
    refute_includes report, 'T3 Code'
  end

  private

  def detected_report(markers)
    environment = SESSION_ENV_CLEARED.merge('ANTIGRAVITY_CONVERSATION_ID' => nil).merge(OUTER, markers)
    original = environment.keys.to_h { |key| [key, ENV.fetch(key, nil)] }
    ENV.update(environment)
    doctor(host: nil, environment: ENV, cursor_stop_hook: true).first
  ensure
    ENV.update(original)
  end
end
