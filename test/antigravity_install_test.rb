# frozen_string_literal: true

require_relative 'antigravity_install_support'

# Verifies Antigravity installation, repair of its ~/.agents/skills link, and ~/.gemini/config/hooks.json management.
class AntigravityInstallTest < Minitest::Test
  include AntigravityInstallSupport

  UNRELATED = {
    'orca-status' => {
      'PreInvocation' => [{ 'type' => 'command', 'command' => 'mine', 'timeout' => 10 }],
      'PostToolUse' => [{ 'matcher' => '*', 'hooks' => [{ 'type' => 'command', 'command' => 'tool' }] }]
    }
  }.freeze

  def test_verify_detects_missing_link_and_repair_restores_it
    install_antigravity
    File.unlink(skill_link)
    refute_predicate invoke('--verify').last, :success?
    assert_includes installed('--repair'), 'Verified Shaka installation'
    assert_equal File.realpath(@source), File.readlink(skill_link)
  end

  def test_install_preserves_other_hook_groups_and_opt_out_removes_only_shaka
    write_hooks(UNRELATED)
    assert_includes installed('--repository', @remote, '--agent', 'antigravity'),
                    'Set the Antigravity update-check hook'
    assert_equal UNRELATED, hooks.except('shaka-update-check')
    assert_equal [{ 'type' => 'command', 'command' => helper_command }], hooks.dig('shaka-update-check', 'SessionStart')
    assert_includes installed('--agent', 'antigravity', '--no-session-hook'),
                    'Removed the Antigravity update-check hook'
    assert_equal UNRELATED, hooks
  end

  def test_unreadable_hooks_skip_by_default_and_stop_explicit_session_hook
    write_hooks('{ not json')
    output = refused('--repository', @remote, '--agent', 'antigravity', '--session-hook')
    assert_includes output, 'Antigravity hooks are not valid JSON'
    assert_includes output, 'rerun bin/install without --session-hook'
    refute_path_exists skill_link
    assert_includes installed('--repository', @remote, '--agent', 'antigravity'),
                    'Skipped the Antigravity update-check hook'
    assert_equal '{ not json', File.read(hooks_path)
  end

  def test_combined_claude_and_antigravity_manage_both_hooks
    output = installed('--repository', @remote, '--agent', 'claude', '--agent', 'antigravity')
    assert_includes output, 'Set the Claude Code update-check hook'
    assert_includes output, 'Set the Antigravity update-check hook'
    removal = installed('--agent', 'claude', '--agent', 'antigravity', '--no-session-hook')
    assert_includes removal, 'Removed the Claude Code update-check hook'
    assert_includes removal, 'Removed the Antigravity update-check hook'
    assert_empty hooks
  end

  def test_symlinked_hooks_file_stays_a_symlink_and_reinstall_replaces_old_hook
    link_hooks_file
    hook('/old/skills/shaka/scripts/shaka').apply(true)
    hook('/new place/skills/shaka/scripts/shaka').apply(true)
    assert File.symlink?(hooks_path)
    assert_equal ['/new\\ place/skills/shaka/scripts/shaka update-check --session-start'], shaka_commands
  end

  private

  def link_hooks_file
    real = File.join(@directory, 'dotfiles', 'hooks.json')
    FileUtils.mkdir_p([File.dirname(real), File.dirname(hooks_path)])
    File.write(real, JSON.generate(UNRELATED))
    File.symlink(real, hooks_path)
  end

  def hook(path) = Shaka::Install::SessionHook.new(path, home: @home, agent: 'antigravity')

  def write_hooks(value)
    FileUtils.mkdir_p(File.dirname(hooks_path))
    File.write(hooks_path, value.is_a?(String) ? value : JSON.generate(value))
  end

  def refused(*) = invoke(*).tap { |output, status| refute_predicate status, :success?, output }.first
end
