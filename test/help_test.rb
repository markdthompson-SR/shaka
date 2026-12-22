# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'shellwords'
require 'shaka/help'

module HelpTestIsolation
  private

  def with_isolated_env
    Dir.mktmpdir do |dir|
      home = FileUtils.mkdir_p(File.join(dir, 'home')).first
      sentinel = File.join(dir, 'contacted')
      %w[gh git].each { |tool| stub_tool(dir, tool, sentinel) }
      yield dir, home, sentinel
    end
  end

  def stub_tool(dir, name, sentinel)
    if Gem.win_platform?
      File.write(File.join(dir, "#{name}.cmd"), "@echo off\r\ntype nul > \"%~dp0contacted\"\r\nexit /b 1\r\n")
    else
      path = File.join(dir, name)
      File.write(path, "#!/bin/sh\ntouch -- #{Shellwords.escape(sentinel)}\nexit 1\n")
      File.chmod(0o755, path)
    end
  end

  def run_help(dir, home, *, call_log: 'off')
    env = { 'HOME' => home, 'PATH' => [dir, ENV.fetch('PATH')].join(File::PATH_SEPARATOR),
            'SHAKA_NOTICES' => nil, 'SHAKA_CALL_LOG' => call_log }
    Open3.capture3(env, *SHAKA_COMMAND, 'help', *, chdir: dir)
  end
end

class HelpTest < Minitest::Test
  include HelpTestIsolation

  COMMAND = SHAKA_COMMAND
  REPO_ROOT = File.realpath(File.expand_path('..', __dir__))

  def test_help_lists_topics_offline_with_default_env_and_writes_no_notice_state
    with_isolated_env do |dir, home, sentinel|
      output, error, status = run_help(dir, home, call_log: nil)

      assert_predicate status, :success?, error
      assert_empty error
      %w[setup tasks reviews settings].each { |topic| assert_includes output, topic }
      assert_includes output, 'add its name after help'
      assert_includes output, 'add: merging'
      refute_path_exists sentinel
      assert_only_call_log_written(home)
    end
  end

  def test_help_writes_nothing_to_home_when_call_log_is_off
    with_isolated_env do |dir, home, sentinel|
      _output, error, status = run_help(dir, home, call_log: 'off')

      assert_predicate status, :success?, error
      assert_empty error
      refute_path_exists sentinel
      assert_empty Dir.children(home)
    end
  end

  def test_help_topic_shows_prompts_url_and_local_guide_with_anchor
    with_isolated_env do |dir, home, sentinel|
      output, error, status = run_help(dir, home, 'merging')

      assert_predicate status, :success?, error
      assert_empty error
      assert_includes output, 'working-with-shaka.md#choose-a-merge-policy'
      assert_includes output, "Local guide: #{File.join(REPO_ROOT, 'docs/working-with-shaka.md')}#choose-a-merge-policy"
      refute_path_exists sentinel
    end
  end

  def test_help_resolves_topic_aliases_case_insensitively
    { 'CONFIG' => 'docs/settings-guide.md', 'doctor' => 'docs/getting-started.md' }.each do |topic, doc|
      output, error, status = Open3.capture3(*COMMAND, 'help', topic)
      assert_predicate status, :success?, error
      assert_empty error
      assert_includes output, "Guide: https://github.com/shakacode/shaka/blob/main/#{doc}"
    end
  end

  def test_polish_and_its_finish_alias_open_the_same_help_topic
    polish, finish = %w[polish finish].map do |name|
      output, error, status = Open3.capture3(*COMMAND, 'help', name, '--json')
      assert_predicate status, :success?, error
      JSON.parse(output)
    end

    assert_equal %w[polish polish-a-teammates-pr], polish.values_at('id', 'anchor')
    assert_equal polish, finish
  end

  def test_the_polish_helper_keeps_its_finish_command_name
    output, error, status = Open3.capture3(*COMMAND, 'finish', '--help')

    assert_predicate status, :success?, error
    assert_includes output, 'Usage: shaka finish OWNER/REPO NUMBER|PR_URL'
  end

  def test_help_flag_prints_usage_and_respects_double_dash_delimiter
    output, error, status = Open3.capture3(*COMMAND, 'help', 'merging', '--help')
    assert_predicate status, :success?, error
    assert_includes output, 'Usage: shaka help [TOPIC] [--json]'

    _out, err, fail_status = Open3.capture3(*COMMAND, 'help', 'merging', '--', '--help')
    refute_predicate fail_status, :success?
    assert_includes err, 'unknown help topic'
  end

  def test_help_json_returns_all_topics
    all_output, all_error, all_status = Open3.capture3(*COMMAND, 'help', '--json')
    assert_predicate all_status, :success?, all_error
    refute_empty JSON.parse(all_output).fetch('topics')
  end

  def test_help_json_accepts_flag_before_or_after_topic_under_posixly_correct
    orders = [%w[--json merging], %w[merging --json]]
    [nil, '1'].each do |posix|
      orders.each do |args|
        output, error, status = Open3.capture3({ 'POSIXLY_CORRECT' => posix }, *COMMAND, 'help', *args)
        assert_predicate status, :success?, error
        topic = JSON.parse(output)
        assert_equal %w[merging choose-a-merge-policy], [topic['id'], topic['anchor']]
      end
    end
  end

  def test_help_usage_and_errors
    [%w[help], %w[--help], %w[--json --help]].each do |args|
      output, error, status = Open3.capture3(*COMMAND, 'help', *args)
      assert_predicate status, :success?, error
      assert_includes output, 'Usage: shaka help [TOPIC] [--json]'
    end

    [%w[not-a-real-topic], %w[--json not-a-real-topic], %w[--json setup extra], %w[setup extra]].each do |args|
      _output, error, status = Open3.capture3(*COMMAND, 'help', *args)
      refute_predicate status, :success?
      assert_includes error, 'shaka help'
    end
  end

  private

  def assert_only_call_log_written(home)
    state_dir = File.join(home, '.local/state/shaka')
    assert_equal ['calls.jsonl'], Dir.children(state_dir)
    record = JSON.parse(File.readlines(File.join(state_dir, 'calls.jsonl')).last)
    assert_equal 'help', record.fetch('command')
  end
end

class HelpLocalGuideSafetyTest < Minitest::Test
  def test_missing_local_docs_omits_local_guide_line
    Dir.mktmpdir do |empty_root|
      topic = Shaka::Help::Catalog.load(source_root: empty_root).find('setup')
      assert_nil topic['local_doc']
      refute_includes Shaka::Help::Formatter.topic(topic), 'Local guide:'
    end
  end

  def test_sibling_docs_outside_shaka_checkout_omit_local_guide_line
    Dir.mktmpdir do |parent_dir|
      docs_dir = FileUtils.mkdir_p(File.join(parent_dir, 'docs')).first
      File.write(File.join(docs_dir, 'getting-started.md'), "# Unrelated guide\n")

      topic = Shaka::Help::Catalog.load(source_root: parent_dir).find('setup')
      assert_nil topic['local_doc']
      refute_includes Shaka::Help::Formatter.topic(topic), 'Local guide:'
    end
  end

  def test_symlinked_doc_outside_checkout_omits_local_guide_line
    Dir.mktmpdir do |dir|
      outside = File.join(dir, 'outside.md')
      File.write(outside, "# Outside\n")
      checkout = create_fake_checkout(File.join(dir, 'checkout'))
      symlink_or_skip(outside, File.join(checkout, 'docs', 'getting-started.md'))

      topic = Shaka::Help::Catalog.load(source_root: checkout).find('setup')
      assert_nil topic['local_doc']
      refute_includes Shaka::Help::Formatter.topic(topic), 'Local guide:'
    end
  end

  def test_writable_local_guide_omits_local_guide_line
    with_fake_guide do |checkout, guide|
      assert_equal File.realpath(guide), local_setup_doc(checkout)
      File.chmod(0o664, guide)
      assert_nil local_setup_doc(checkout)
    end
  end

  def test_writable_local_docs_directory_omits_local_guide_line
    with_fake_guide do |checkout, guide|
      File.chmod(0o775, File.dirname(guide))
      assert_nil local_setup_doc(checkout)
    end
  end

  private

  def with_fake_guide
    skip 'POSIX file modes unavailable on Windows' if Gem.win_platform?

    Dir.mktmpdir do |dir|
      checkout = create_fake_checkout(File.join(dir, 'checkout'))
      guide = File.join(checkout, 'docs', 'getting-started.md')
      File.write(guide, "# Getting started\n")
      File.chmod(0o644, guide)
      yield checkout, guide
    end
  end

  def local_setup_doc(checkout)
    Shaka::Help::Catalog.load(source_root: checkout).find('setup')['local_doc']
  end

  def create_fake_checkout(root)
    %w[shaka.gemspec docs/sidebars.json skills/shaka/SKILL.md].each do |rel|
      path = File.join(root, rel)
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, '')
    end
    root
  end

  def symlink_or_skip(target, link)
    File.symlink(target, link)
  rescue NotImplementedError, Errno::EACCES
    skip 'Symlinks unavailable in this environment'
  end
end

class HelpCatalogTest < Minitest::Test
  REPO_ROOT = File.realpath(File.expand_path('..', __dir__))

  def test_corrupt_or_missing_catalog_raises_shaka_error
    Dir.mktmpdir do |dir|
      fixtures = { 'syntax.yml' => ":\n  - [unterminated\n", 'bad_topics.yml' => "groups: []\ntopics:\n",
                   'bad_groups.yml' => "groups:\ntopics: []\n" }
      paths = fixtures.map { |name, body| File.join(dir, name).tap { |path| File.write(path, body) } }
      (paths + [File.join(dir, 'missing.yml')]).each do |path|
        assert_raises(Shaka::Error) { Shaka::Help::Catalog.load(path:) }
      end
    end
  end

  def test_topic_card_names_each_hosts_invocation
    card = Shaka::Help::Formatter.topic(Shaka::Help::Catalog.load.find('reviews'))

    assert_includes card, 'Codex use $shaka'
    assert_includes card, 'Antigravity, Claude Code, Cursor, OpenCode, or Copilot use /shaka'
    assert_includes Shaka::Help::Formatter.overview(Shaka::Help::Catalog.load), Shaka::Help::Formatter::HOST_LINE
  end

  TOWER_HELP_LINES = [
    'Codex: $mct in a master chat, then $rct in each repository chat',
    'Claude Code: /mct-claude in a master chat, then /rct-claude in each repository chat',
    'Antigravity: /mct-antigravity in a master chat, then /rct-antigravity in each repository chat',
    'T3 Code: /mct-t3 ($mct-t3 in Codex) in a master thread, ' \
    'then /rct-t3 ($rct-t3 in Codex) in each repository thread'
  ].freeze

  def test_towers_topic_prints_each_hosts_command
    output, error, status = Open3.capture3(*SHAKA_COMMAND, 'help', 'towers')

    assert_predicate status, :success?, error
    assert_empty error
    TOWER_HELP_LINES.each { |line| assert_includes output, line }
    refute_includes output.lines, "  /rct\n"
  end

  def test_topic_keys_groups_fields_docs_and_anchors_are_valid
    catalog = Shaka::Help::Catalog.load
    group_ids = catalog.groups.map { it.fetch('id') }
    keys = catalog.topics.flat_map { |topic| [topic.fetch('id'), *topic.fetch('aliases')] }
    assert_equal keys.uniq, keys, 'Help topic IDs and aliases must be unique'
    catalog.topics.each { |topic| assert_valid_topic(topic, group_ids) }
  end

  private

  def assert_valid_topic(topic, group_ids)
    assert_includes group_ids, topic.fetch('group')
    %w[title summary].each { |key| refute_empty topic.fetch(key).to_s.strip }
    refute_empty Array(topic.fetch('prompts'))
    assert_doc_and_anchor(topic)
  end

  def assert_doc_and_anchor(topic)
    path = File.join(REPO_ROOT, topic.fetch('doc'))
    assert_path_exists path
    return unless topic['anchor']

    assert_includes heading_slugs(path), topic['anchor'], "Missing anchor ##{topic['anchor']} in #{topic['doc']}"
  end

  def heading_slugs(path)
    File.readlines(path, encoding: 'UTF-8').grep(/\A#+ /).map do |line|
      line.sub(/\A#+ /, '').strip.downcase.gsub(/[^\w\s-]/, '').gsub(/\s+/, '-')
    end
  end
end
