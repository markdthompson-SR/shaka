# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/script_command'
require 'fileutils'
require 'json'
require 'open3'
require 'socket'
require 'stringio'
require 'tmpdir'
require 'shaka/hosts/antigravity_chat_name'

# Minimal loopback HTTP server for exercising AntigravityChatName over real TCP sockets.
class FakeConversationServer
  attr_reader :port, :requests

  def initialize(annotations: {}, csrf: 'secret-token-xyz', update_status: 200, readback_title: nil,
                 raw_response: nil)
    @annotations = annotations.dup
    @csrf = csrf
    @update_status = update_status
    @readback_title = readback_title
    @raw_response = raw_response
    @empty_update_body = false
    @requests = []
    @server = TCPServer.new('127.0.0.1', 0)
    @port = @server.addr[1]
    @thread = Thread.new { serve_loop }
  end

  attr_writer :empty_update_body

  def title=(title)
    @annotations = @annotations.merge('title' => title)
  end

  def close
    @server.close unless @server.closed?
    @thread.join(2)
  end

  private

  def serve_loop
    loop do
      socket = @server.accept
      handle(socket)
    end
  rescue IOError, Errno::EBADF
    nil
  end

  def handle(socket)
    request = read_request(socket)
    return unless request

    @requests << request
    return socket.write(@raw_response) if @raw_response

    code, body = route(request)
    write_response(socket, code, body)
  ensure
    socket.close unless socket.closed?
  end

  def read_request(socket)
    line = socket.gets
    return nil unless line

    method, path = line.split(' ', 3)
    headers = read_headers(socket)
    body = socket.read(headers['content-length'].to_i)
    { method:, path:, headers:, body: }
  end

  def read_headers(socket)
    headers = {}
    while (line = socket.gets) && line != "\r\n"
      key, value = line.split(':', 2)
      headers[key.downcase] = value.to_s.strip
    end
    headers
  end

  def route(request)
    return [401, { 'code' => 'unauthenticated' }] unless request[:headers]['x-codeium-csrf-token'] == @csrf

    dispatch(request[:path], JSON.parse(request[:body]))
  end

  def dispatch(path, payload)
    if path.end_with?('/UpdateConversation')
      return [@update_status, { 'code' => 'permission_denied' }] unless @update_status == 200

      @annotations = payload.fetch('annotations')
      @annotations = @annotations.merge('title' => @readback_title) if @readback_title
      return [200, :empty] if @empty_update_body
    end
    [200, { 'id' => payload['conversationId'], 'annotations' => @annotations, 'state' => { 'summary' => 'prompt' } }]
  end

  def write_response(socket, code, payload)
    body = payload == :empty ? '' : JSON.generate(payload)
    socket.write("HTTP/1.1 #{code} OK\r\nContent-Type: application/json\r\n" \
                 "Content-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
  end
end

module AntigravityChatNameTestSupport
  SCRIPT = File.expand_path('../skills/shaka/scripts/antigravity-chat-name', __dir__)
  CSRF = 'secret-csrf-token-do-not-leak'

  def with_server(**)
    Dir.mktmpdir do |state_dir|
      server = FakeConversationServer.new(csrf: CSRF, **)
      yield server, server_env(server, state_dir)
    ensure
      server&.close
    end
  end

  def server_env(server, state_dir)
    {
      'ANTIGRAVITY_LS_ADDRESS' => "127.0.0.1:#{server.port}",
      'ANTIGRAVITY_CSRF_TOKEN' => CSRF,
      'ANTIGRAVITY_CONVERSATION_ID' => 'conv-1392',
      'XDG_STATE_HOME' => state_dir
    }
  end

  def run_cli_json(argv, env:)
    status, raw = run_cli(argv, env:)
    [status, JSON.parse(raw)]
  end

  def run_cli(argv, env:)
    stdout = StringIO.new
    status = Shaka::AntigravityChatName.run(argv, env:, stdout:)
    [status, stdout.string]
  end

  def run_with_title_file(env, content, previous: nil)
    Dir.mktmpdir do |dir|
      argv = ['--title-file', write_temp_file(dir, 'title.txt', content)]
      argv += ['--previous-file', write_temp_file(dir, 'prev.txt', previous)] if previous
      run_cli_json(argv, env:)
    end
  end

  def write_temp_file(dir, name, content)
    path = File.join(dir, name)
    File.binwrite(path, content)
    path
  end

  def assert_rename_succeeds(env, title)
    assert_equal [0, { 'status' => 'renamed', 'title' => title }], run_with_title_file(env, title)
  end

  def assert_preserved(env, title, expected)
    assert_equal [0, { 'status' => 'preserved', 'title' => expected }], run_with_title_file(env, title)
  end

  def write_saved_title(base, title)
    dir = File.join(base, 'shaka', 'antigravity-titles')
    FileUtils.mkdir_p(dir)
    File.write(File.join(dir, "#{Digest::SHA256.hexdigest('conv-1392')}.txt"), "#{title}\n")
  end

  def assert_bodyless_mismatch_leaves_no_state
    with_server(readback_title: 'Other title') do |server, env|
      server.empty_update_body = true
      assert_equal [1, { 'status' => 'fallback', 'reason' => 'readback_mismatch', 'title' => 'Other title' }],
                   run_with_title_file(env, 'SHAKA #1392 · Mismatch')
      refute_path_exists File.join(env['XDG_STATE_HOME'], 'shaka', 'antigravity-titles')
    end
  end

  def assert_concurrent_state_init_succeeds
    Dir.mktmpdir do |state_dir|
      store = Shaka::AntigravityChatName::StateStore.new(state_dir, check_ancestors: true)
      inject_eexist_race(store)
      assert store.write('conv-race', 'SHAKA #1392 · Concurrent')
      assert_equal 'SHAKA #1392 · Concurrent', store.read('conv-race')
    end
  end

  def inject_eexist_race(store)
    store.define_singleton_method(:mkdir_private) do |entry|
      Dir.mkdir(entry, 0o700)
      raise Errno::EEXIST, entry if entry.end_with?('/shaka')
    end
  end
end

class AntigravityChatNameTest < Minitest::Test
  include AntigravityChatNameTestSupport

  def test_renames_untitled_conversation_and_merges_annotations_with_special_chars
    with_server(annotations: { 'pinned' => true }) do |server, env|
      title = 'SHAKA #1392 · Rename "Antigravity" \\ chats'
      status, parsed = run_with_title_file(env, "#{title}\n")

      assert_equal 0, status
      assert_equal({ 'status' => 'renamed', 'title' => title }, parsed)
      assert_update_request(server, { 'pinned' => true, 'title' => title })
    end
  end

  def test_replaces_initial_auto_title_and_preserves_later_edits
    with_server(annotations: { 'title' => 'Shaka 1529', 'pinned' => true }) do |server, env|
      assert_rename_succeeds(env, 'SHAKA #1529 · New title')
      assert_update_request(server, { 'pinned' => true, 'title' => 'SHAKA #1529 · New title' })

      server.title = 'User custom title'
      before = server.requests.length
      assert_preserved(env, 'SHAKA PR #1530 · Should not overwrite', 'User custom title')
      assert_equal before + 1, server.requests.length
    end
  end

  def test_replaces_initial_auto_title_through_shipped_script_without_previous
    with_server(annotations: { 'title' => 'Shaka 1529', 'pinned' => true }) do |server, env|
      out, status = run_script_with_files(env, 'SHAKA #1529 · Script title', nil)
      assert_predicate status, :success?
      assert_equal({ 'status' => 'renamed', 'title' => 'SHAKA #1529 · Script title' }, JSON.parse(out))
      assert_update_request(server, { 'pinned' => true, 'title' => 'SHAKA #1529 · Script title' })
    end
  end

  def test_preserves_existing_title_when_previous_mismatches
    with_server(annotations: { 'title' => 'Shaka 1529' }) do |server, env|
      status, parsed = run_with_title_file(env, 'SHAKA #1529 · New title', previous: 'SHAKA #1529 · Other')
      assert_equal 0, status
      assert_equal({ 'status' => 'preserved', 'title' => 'Shaka 1529' }, parsed)
      assert(server.requests.all? { it[:path].end_with?('/GetConversation') })
    end
  end

  def test_initial_matching_title_records_state_without_extra_update
    with_server(annotations: { 'title' => 'SHAKA #1529 · Already set' }) do |server, env|
      assert_rename_succeeds(env, 'SHAKA #1529 · Already set')
      assert_equal 1, server.requests.length
      assert_rename_succeeds(env, 'SHAKA PR #1530 · Follow-up')
    end
  end

  def test_updates_title_through_script_with_disable_gems_and_matching_previous
    with_server(annotations: { 'title' => 'SHAKA #1392 · Intake title', 'pinned' => true }) do |server, env|
      out, status = run_script_with_files(env, 'SHAKA PR #1400 · PR title', 'SHAKA #1392 · Intake title')

      assert_predicate status, :success?
      assert_equal({ 'status' => 'renamed', 'title' => 'SHAKA PR #1400 · PR title' }, JSON.parse(out))
      assert_update_request(server, { 'pinned' => true, 'title' => 'SHAKA PR #1400 · PR title' })
    end
  end

  def test_get_reads_current_title_via_numeric_loopback_and_disables_proxy
    with_server(annotations: { 'title' => 'SHAKA #1392 · Current' }) do |server, env|
      localhost_env = env.merge('ANTIGRAVITY_LS_ADDRESS' => "localhost:#{server.port}")
      client = Shaka::AntigravityChatName::Client.from_env(localhost_env)
      http = client.build_http('127.0.0.1')
      refute_predicate http, :proxy_from_env?
      assert_nil http.proxy_address

      status, parsed = run_cli_json(['--get'], env: localhost_env)
      assert_equal 0, status
      assert_equal({ 'status' => 'ok', 'title' => 'SHAKA #1392 · Current' }, parsed)
    end
  end

  private

  def assert_update_request(server, expected_annotations)
    assert_equal 3, server.requests.length
    assert_equal expected_annotations, JSON.parse(server.requests[1][:body])['annotations']
    assert_equal CSRF, server.requests[1][:headers]['x-codeium-csrf-token']
  end

  def run_script_with_files(env, title, previous)
    Dir.mktmpdir do |dir|
      args = ['--title-file', write_temp_file(dir, 'title.txt', "#{title}\n")]
      args += ['--previous-file', write_temp_file(dir, 'prev.txt', "#{previous}\n")] if previous
      isolated = env.merge('RUBYOPT' => '-rnonexistent_shaka_test_gem',
                           'LC_ALL' => nil, 'LC_CTYPE' => nil, 'LANG' => nil)
      out, err, status = Open3.capture3(isolated, *script_command(SCRIPT), *args)
      assert_equal '', err
      [out, status]
    end
  end
end

class AntigravityChatNameFallbackTest < Minitest::Test
  include AntigravityChatNameTestSupport

  NON_LOOPBACK = %w[evil.example.com:80 localhost@evil.com:80 localhost:52620/path
                    localhost [::1] http://localhost:52620].freeze

  def test_fallbacks_on_non_loopback_addresses
    NON_LOOPBACK.each do |addr|
      env = { 'ANTIGRAVITY_LS_ADDRESS' => addr, 'ANTIGRAVITY_CSRF_TOKEN' => CSRF, 'ANTIGRAVITY_CONVERSATION_ID' => 'c' }
      status, parsed = run_cli_json(['--get'], env:)
      assert_equal 1, status
      assert_equal({ 'status' => 'fallback', 'reason' => 'non_loopback_address' }, parsed)
    end
  end

  def test_fallbacks_on_missing_env_through_script
    env = { 'ANTIGRAVITY_LS_ADDRESS' => nil, 'ANTIGRAVITY_CSRF_TOKEN' => nil,
            'RUBYOPT' => '-rnonexistent_shaka_test_gem' }
    out, err, status = Open3.capture3(env, *script_command(SCRIPT), '--get')
    assert_equal 1, status.exitstatus
    assert_equal '', err
    assert_equal({ 'status' => 'fallback', 'reason' => 'missing_env' }, JSON.parse(out))
  end

  def test_fallbacks_on_malformed_csrf_without_requests_or_leak
    with_server do |server, env|
      bad_csrf = "secret\r\nInjected: 1"
      bad = env.merge('ANTIGRAVITY_CSRF_TOKEN' => bad_csrf)
      out, err, status = Open3.capture3(bad, *script_command(SCRIPT), '--get')
      assert_equal 1, status.exitstatus
      assert_equal '', err
      assert_equal({ 'status' => 'fallback', 'reason' => 'invalid_env' }, JSON.parse(out))
      refute_includes out, 'secret'
      assert_empty server.requests
    end
  end

  def test_fallbacks_on_invalid_address_encoding
    with_server do |server, env|
      bad_addr = "127.0.0.1:\xFF".dup.force_encoding(Encoding::UTF_8)
      status, parsed = run_cli_json(['--get'], env: env.merge('ANTIGRAVITY_LS_ADDRESS' => bad_addr))
      assert_equal 1, status
      assert_equal({ 'status' => 'fallback', 'reason' => 'invalid_env' }, parsed)
      assert_empty server.requests
    end
  end

  def test_fallbacks_on_auth_error_without_leaking_csrf
    with_server(csrf: 'different-token') do |_server, env|
      status, raw = run_cli(['--get'], env:)
      assert_equal 1, status
      assert_equal({ 'status' => 'fallback', 'reason' => 'http_401' }, JSON.parse(raw))
      refute_includes raw, CSRF
    end
  end

  def test_fallbacks_on_malformed_http_response
    with_server(raw_response: "NOT HTTP\r\n\r\n") do |_server, env|
      status, parsed = run_cli_json(['--get'], env:)
      assert_equal 1, status
      assert_equal({ 'status' => 'fallback', 'reason' => 'request_failed' }, parsed)
    end
  end

  def test_fallbacks_on_unexpected_get_conversation_shape_without_updating
    raw = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}"
    assert_invalid_get_shape(raw_response: raw)
    assert_invalid_get_shape(annotations: { 'title' => 123 })
    assert_invalid_get_shape(annotations: ['x'])
  end

  def assert_invalid_get_shape(**)
    with_server(**) do |server, env|
      assert_equal [1, { 'status' => 'fallback', 'reason' => 'invalid_response' }],
                   run_with_title_file(env, 'SHAKA #1392 · New title')
      assert_equal 1, server.requests.length
      assert server.requests.first[:path].end_with?('/GetConversation')
    end
  end

  def test_fallbacks_on_readback_mismatch
    with_server(readback_title: 'Server rewrote title') do |_server, env|
      status, parsed = run_with_title_file(env, 'SHAKA #1392 · Expected')

      assert_equal 1, status
      assert_equal({ 'status' => 'fallback', 'reason' => 'readback_mismatch', 'title' => 'Server rewrote title' },
                   parsed)
    end
  end

  def test_rejects_double_newline_invalid_utf8_and_bad_arguments_with_zero_requests
    with_server do |server, env|
      assert_invalid_title(server, env, "SHAKA #1392 · Title\n\n")
      assert_invalid_title(server, env, "SHAKA #1392 · \xFF\xFE".b)
      assert_invalid_args(env, ['positional-title'])
      assert_invalid_args(env, [])
      assert_invalid_args(env, ['--title-file', '/nonexistent/path/title.txt'])
      assert_invalid_args(env, ['--title-file', Dir.tmpdir])
      assert_empty server.requests
    end
  end

  private

  def assert_invalid_title(server, env, content)
    status, parsed = run_with_title_file(env, content)
    assert_equal 1, status
    assert_equal({ 'status' => 'fallback', 'reason' => 'invalid_title' }, parsed)
    assert_empty server.requests
  end

  def assert_invalid_args(env, argv)
    status, parsed = run_cli_json(argv, env:)
    assert_equal 1, status
    assert_equal({ 'status' => 'fallback', 'reason' => 'invalid_arguments' }, parsed)
  end
end

class AntigravityChatNameLauncherTest < Minitest::Test
  include AntigravityChatNameTestSupport

  def test_installed_layouts_refuse_path_ruby_when_record_missing_or_empty
    assert_broken_install_refuses_sentinel('.git/shaka-install.json', nil)
    assert_broken_install_refuses_sentinel('.shaka-install.json', '../.shaka-ruby')
  end

  def test_uninstalled_checkout_with_older_ruby_returns_structured_fallback
    Dir.mktmpdir do |dir|
      old_ruby = File.join(dir, 'old-ruby')
      File.write(old_ruby, "#!/bin/sh\nexit 1\n")
      File.chmod(0o755, old_ruby)
      out, err, status = Open3.capture3({ 'SHAKA_RUBY' => old_ruby }, *script_command(SCRIPT), '--get')
      assert_equal 1, status.exitstatus
      assert_equal '', err
      assert_equal({ 'status' => 'fallback', 'reason' => 'ruby_unavailable' }, JSON.parse(out))
    end
  end

  def test_script_ignores_rubylib_sentinel_and_bypasses_child_process_http_proxy
    with_server(annotations: { 'title' => 'SHAKA #1392 · Direct' }) do |_server, env|
      with_rubylib_and_proxy(env) do |proxied, hits|
        out, err, status = Open3.capture3(proxied, *script_command(SCRIPT), '--get')
        assert_predicate status, :success?, err
        assert_equal({ 'status' => 'ok', 'title' => 'SHAKA #1392 · Direct' }, JSON.parse(out))
        assert_empty hits
      end
    end
  end

  def test_update_refusal_after_get_returns_fallback_without_retry_or_csrf_leak
    with_server(update_status: 403) do |server, env|
      status, parsed = run_with_title_file(env, 'SHAKA #1392 · Blocked')

      assert_equal 1, status
      assert_equal({ 'status' => 'fallback', 'reason' => 'http_403' }, parsed)
      assert_equal 2, server.requests.length
      refute_includes JSON.generate(parsed), CSRF
    end
  end

  private

  def assert_broken_install_refuses_sentinel(marker, empty_record)
    Dir.mktmpdir do |dir|
      script, bin_dir, sentinel = prepare_broken_install(dir, marker, empty_record)
      env = { 'SHAKA_RUBY' => nil, 'PATH' => [bin_dir, ENV.fetch('PATH', '')].join(File::PATH_SEPARATOR) }
      out, err, status = Open3.capture3(env, *script_command(script), '--get')
      assert_equal 1, status.exitstatus
      assert_equal '', err
      assert_equal({ 'status' => 'fallback', 'reason' => 'ruby_unavailable' }, JSON.parse(out))
      refute_path_exists sentinel
    end
  end

  def prepare_broken_install(dir, marker, empty_record)
    pkg = File.join(dir, 'pkg')
    script = File.join(pkg, 'skills/shaka/scripts/antigravity-chat-name')
    FileUtils.mkdir_p([File.dirname(script), File.dirname(File.join(pkg, marker))])
    FileUtils.cp(SCRIPT, script)
    File.write(File.join(pkg, marker), "{}\n")
    File.write(File.expand_path(empty_record, pkg), "\n") if empty_record
    bin_dir, sentinel = write_sentinel_ruby(dir)
    [script, bin_dir, sentinel]
  end

  def write_sentinel_ruby(dir)
    bin_dir = File.join(dir, 'bin')
    sentinel = File.join(dir, 'sentinel-ran')
    FileUtils.mkdir_p(bin_dir)
    ruby = File.join(bin_dir, 'ruby')
    File.write(ruby, "#!/bin/sh\necho ran > '#{sentinel}'\nexit 0\n")
    File.chmod(0o755, ruby)
    [bin_dir, sentinel]
  end

  def with_proxy_spy
    proxy = TCPServer.new('127.0.0.1', 0)
    hits = []
    thread = Thread.new { accept_proxy_hits(proxy, hits) }
    yield proxy.addr[1], hits
  ensure
    proxy&.close
    thread&.join(1)
  end

  def accept_proxy_hits(proxy, hits)
    loop { hits << proxy.accept.close }
  rescue IOError, Errno::EBADF
    nil
  end

  def with_rubylib_and_proxy(env)
    Dir.mktmpdir do |lib_dir|
      File.write(File.join(lib_dir, 'json.rb'), "raise 'RUBYLIB sentinel loaded'\n")
      with_proxy_spy do |proxy_port, hits|
        proxy_url = "http://127.0.0.1:#{proxy_port}"
        yield env.merge('RUBYLIB' => lib_dir, 'HTTP_PROXY' => proxy_url, 'http_proxy' => proxy_url), hits
      end
    end
  end
end

class AntigravityChatNameStateTest < Minitest::Test
  include AntigravityChatNameTestSupport

  def test_automatic_state_persists_across_turns_and_preserves_later_user_edits
    with_server do |server, env|
      target = assert_persists_under_group_umask(env)
      before = server.requests.length
      assert_rename_succeeds(target, 'SHAKA PR #1405 · Updated')
      assert_equal before + 1, server.requests.length
      server.title = 'User custom title'
      assert_preserved(target, 'SHAKA PR #1405 · Should not overwrite', 'User custom title')
    end
  end

  def test_bodyless_update_response_confirms_or_reports_mismatch
    with_server do |server, env|
      server.empty_update_body = true
      assert_rename_succeeds(env, 'SHAKA #1392 · Empty ack')
      assert_equal 3, server.requests.length
    end
    assert_bodyless_mismatch_leaves_no_state
  end

  def test_explicit_previous_file_overrides_persisted_state
    with_server do |server, env|
      assert_rename_succeeds(env, 'SHAKA #1392 · Initial')
      server.title = 'SHAKA #1392 · Earlier'
      assert_equal [0, { 'status' => 'renamed', 'title' => 'SHAKA PR #1405 · Explicit' }],
                   run_with_title_file(env, 'SHAKA PR #1405 · Explicit', previous: 'SHAKA #1392 · Earlier')
      assert_equal [0, { 'status' => 'preserved', 'title' => 'SHAKA PR #1405 · Explicit' }],
                   run_with_title_file(env, 'SHAKA PR #1405 · Wrong prev', previous: 'Stale title')
    end
  end

  def test_unwritable_state_reports_unsaved_and_preserves_next_turn
    with_server do |_server, env|
      blocker = File.join(env['XDG_STATE_HOME'], 'not-a-dir')
      File.write(blocker, 'block')
      unwritable = env.merge('XDG_STATE_HOME' => blocker)
      assert_equal [0, { 'status' => 'renamed', 'title' => 'SHAKA #1392 · Unwritable', 'state' => 'unsaved' }],
                   run_with_title_file(unwritable, 'SHAKA #1392 · Unwritable')
      assert_preserved(unwritable, 'SHAKA PR #1405 · Next', 'SHAKA #1392 · Unwritable')
    end
    assert_concurrent_state_init_succeeds
  end

  def test_group_umask_created_root_allows_subsequent_new_conversations
    with_server(annotations: { 'title' => 'Shaka 1529' }) do |server, env|
      prior = File.umask(0o002)
      root = File.join(env['XDG_STATE_HOME'], 'fresh-state')
      target = env.merge('XDG_STATE_HOME' => root)
      assert_rename_succeeds(target, 'SHAKA #1529 · First chat')
      server.title = 'Shaka 1530'
      assert_rename_succeeds(target.merge('ANTIGRAVITY_CONVERSATION_ID' => 'conv-1530'), 'SHAKA #1530 · Second chat')
    ensure
      File.umask(prior) if prior
    end
  end

  def test_concurrent_root_creation_retains_state
    Dir.mktmpdir do |dir|
      root = File.join(dir, 'concurrent-root')
      store = Shaka::AntigravityChatName::StateStore.new(root, check_ancestors: true)
      store.define_singleton_method(:missing_ancestors) do |path|
        FileUtils.mkdir_p(root, mode: 0o700)
        super(path)
      end
      assert store.write('conv-root-race', 'SHAKA #1529 · Concurrent root')
      assert_equal 'SHAKA #1529 · Concurrent root', store.read('conv-root-race')
    end
  end

  def test_home_fallback_persists_across_turns
    with_server do |_server, env|
      home_env = env.merge('XDG_STATE_HOME' => '', 'HOME' => env['XDG_STATE_HOME'])
      assert_rename_succeeds(home_env, 'SHAKA #1392 · Home state')
      assert_rename_succeeds(home_env, 'SHAKA PR #1405 · Home updated')
      root_env = home_env.merge('XDG_STATE_HOME' => '/')
      assert_preserved(root_env, 'SHAKA PR #1405 · Root', 'SHAKA PR #1405 · Home updated')
    end
  end

  private

  def assert_persists_under_group_umask(env)
    prior = File.umask(0o002)
    root = Shaka::AntigravityChatName::StateStore::WINDOWS ? env['XDG_STATE_HOME'] : "#{env['XDG_STATE_HOME']}/dir\\"
    target = env.merge('XDG_STATE_HOME' => root)
    assert_rename_succeeds(target, 'SHAKA #1392 · Initial')
    assert_rename_succeeds(target, 'SHAKA PR #1405 · Updated')
    assert_path_exists File.join(root, 'shaka', 'antigravity-titles')
    target
  ensure
    File.umask(prior) if prior
  end
end

module AntigravityChatNameTrustTestSupport
  def assert_preserved_without_update(server, env, title, expected)
    before = server.requests.length
    assert_preserved(env, title, expected)
    assert_equal before + 1, server.requests.length
    assert server.requests.last[:path].end_with?('/GetConversation')
  end

  def assert_readonly_dir_preserves
    with_server(annotations: { 'title' => 'User title' }) do |server, env|
      dir = yield(env)
      FileUtils.mkdir_p(dir)
      File.chmod(0o500, dir)
      assert_preserved_without_update(server, env, 'SHAKA #1392 · Blocked', 'User title')
    ensure
      File.chmod(0o700, dir) if dir && File.directory?(dir)
    end
  end

  def assert_readonly_root_with_writable_children_preserves
    with_server(annotations: { 'title' => 'User title' }) do |server, env|
      root = env['XDG_STATE_HOME']
      leaf = File.join(root, 'shaka', 'antigravity-titles')
      FileUtils.mkdir_p(leaf, mode: 0o700)
      File.chmod(0o500, root)
      assert_preserved_without_update(server, env, 'SHAKA #1392 · Blocked', 'User title')
      assert_empty Dir.children(leaf)
    ensure
      File.chmod(0o700, root) if root && File.directory?(root)
    end
  end

  def build_symlinked_home_under_shared_parent(base)
    shared = File.join(base, 'shared')
    real_home, state_dir = build_private_home_state_tree(File.join(shared, 'home'))
    File.chmod(0o770, shared)
    File.symlink(real_home, link = File.join(base, 'home-link'))
    [link, state_dir]
  end

  def build_shared_parent_for_home_symlink(base)
    real_home, state_dir = build_private_home_state_tree(File.join(base, 'real-home'))
    shared = File.join(base, 'shared-link-parent')
    FileUtils.mkdir_p(shared)
    File.symlink(real_home, link = File.join(shared, 'home-link'))
    File.chmod(0o770, shared)
    [link, state_dir]
  end

  def build_chained_home_symlink_through_shared_dir(base)
    real_home, state_dir = build_private_home_state_tree(File.join(base, 'target-home'))
    shared = File.join(base, 'shared-hop')
    FileUtils.mkdir_p(shared)
    File.symlink(real_home, mid = File.join(shared, 'mid-link'))
    File.chmod(0o770, shared)
    File.symlink(mid, link = File.join(base, 'private-home-link'))
    [link, state_dir]
  end

  def build_private_home_state_tree(home)
    state_dir = File.join(home, '.local', 'state', 'shaka', 'antigravity-titles')
    FileUtils.mkdir_p(state_dir)
    [home, File.join(home, '.local'), File.join(home, '.local', 'state'),
     File.dirname(state_dir), state_dir].each { |dir| File.chmod(0o700, dir) }
    [home, state_dir]
  end
end

class AntigravityChatNameStateTrustTest < Minitest::Test
  include AntigravityChatNameTestSupport
  include AntigravityChatNameTrustTestSupport

  def test_world_writable_state_dir_is_refused_for_untitled_chat
    skip 'POSIX permission bits do not apply on Windows' if Shaka::AntigravityChatName::StateStore::WINDOWS

    with_server do |_server, env|
      parent = make_world_writable_shaka_dir(env)
      assert_equal [0, { 'status' => 'renamed', 'title' => 'SHAKA #1392 · Public dir', 'state' => 'unsaved' }],
                   run_with_title_file(env, 'SHAKA #1392 · Public dir')
      refute_path_exists File.join(parent, 'antigravity-titles')
    end
  end

  def test_world_writable_state_dir_preserves_existing_title
    skip 'POSIX permission bits do not apply on Windows' if Shaka::AntigravityChatName::StateStore::WINDOWS

    with_server(annotations: { 'title' => 'User title' }) do |server, env|
      make_world_writable_shaka_dir(env)
      assert_preserved_without_update(server, env, 'SHAKA #1392 · Blocked', 'User title')
    end
  end

  def test_world_writable_state_root_preserves_existing_title
    skip 'POSIX permission bits do not apply on Windows' if Shaka::AntigravityChatName::StateStore::WINDOWS

    with_server(annotations: { 'title' => 'User title' }) do |server, env|
      File.chmod(0o777, env['XDG_STATE_HOME'])
      assert_preserved_without_update(server, env, 'SHAKA #1392 · Blocked', 'User title')
      FileUtils.mkdir_p(File.join(env['XDG_STATE_HOME'], 'shaka', 'antigravity-titles'), mode: 0o700)
      assert_preserved_without_update(server, env, 'SHAKA #1392 · Blocked', 'User title')
    end
  end

  def test_private_root_under_shared_parent_preserves_existing_title
    skip 'POSIX permission bits do not apply on Windows' if Shaka::AntigravityChatName::StateStore::WINDOWS

    with_server(annotations: { 'title' => 'User title' }) do |server, env|
      shared_parent = File.join(env['XDG_STATE_HOME'], 'shared')
      private_root = File.join(shared_parent, 'state')
      FileUtils.mkdir_p(private_root)
      File.chmod(0o700, private_root)
      File.chmod(0o770, shared_parent)
      assert_preserved_without_update(server, env.merge('XDG_STATE_HOME' => private_root), 'SHAKA #1392 · Blocked',
                                      'User title')
    end
  end

  def test_symlinked_home_under_shared_parent_preserves_existing_title
    skip 'POSIX permission bits do not apply on Windows' if Shaka::AntigravityChatName::StateStore::WINDOWS

    with_server(annotations: { 'title' => 'User title' }) do |server, env|
      [build_symlinked_home_under_shared_parent(env['XDG_STATE_HOME']),
       build_shared_parent_for_home_symlink(env['XDG_STATE_HOME']),
       build_chained_home_symlink_through_shared_dir(env['XDG_STATE_HOME'])].each do |link, state_dir|
        home_env = env.merge('XDG_STATE_HOME' => '', 'HOME' => link)
        assert_preserved_without_update(server, home_env, 'SHAKA #1392 · Blocked', 'User title')
        assert_empty Dir.children(state_dir)
      end
    end
  end

  def test_readonly_state_directories_preserve_existing_title
    skip 'POSIX permission bits do not apply on Windows' if Shaka::AntigravityChatName::StateStore::WINDOWS

    assert_readonly_dir_preserves { |env| env['XDG_STATE_HOME'] }
    assert_readonly_dir_preserves { |env| File.join(env['XDG_STATE_HOME'], 'shaka', 'antigravity-titles') }
    assert_readonly_root_with_writable_children_preserves
  end

  def test_corrupt_state_file_preserves_existing_title
    with_server(annotations: { 'title' => 'User title' }) do |server, env|
      write_saved_title(env['XDG_STATE_HOME'], "line1\nline2")
      assert_preserved_without_update(server, env, 'SHAKA #1392 · Blocked', 'User title')
    end
  end

  def test_symlinked_state_file_and_root_are_refused
    assert_symlinked_state_file_refused
    assert_symlinked_state_root_refused
  end

  private

  def make_world_writable_shaka_dir(env)
    parent = File.join(env['XDG_STATE_HOME'], 'shaka')
    FileUtils.mkdir_p(parent)
    File.chmod(0o777, parent)
    parent
  end

  def assert_symlinked_state_file_refused
    with_server(annotations: { 'title' => 'User title' }) do |_server, env|
      dir = File.join(env['XDG_STATE_HOME'], 'shaka', 'antigravity-titles')
      FileUtils.mkdir_p(dir)
      File.write(target = File.join(env['XDG_STATE_HOME'], 'target.txt'), "User title\n")
      File.symlink(target, File.join(dir, "#{Digest::SHA256.hexdigest('conv-1392')}.txt"))
      assert_preserved(env, 'SHAKA #1392 · Blocked', 'User title')
    end
  end

  def assert_symlinked_state_root_refused
    with_server(annotations: { 'title' => 'User title' }) do |_server, env|
      real = File.join(env['XDG_STATE_HOME'], 'real')
      [real, File.join(real, 'state')].each { |base| write_saved_title(base, 'User title') }
      File.symlink(real, link = File.join(env['XDG_STATE_HOME'], 'link'))
      ["#{link}/", "#{link}/.", "#{link}/./", File.join(link, 'state')].each do |path|
        assert_preserved(env.merge('XDG_STATE_HOME' => path), 'SHAKA #1392 · Blocked', 'User title')
      end
    end
  end
end
