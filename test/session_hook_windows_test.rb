# frozen_string_literal: true

require_relative 'test_helper'
require 'fileutils'
require 'json'
require 'shaka/install/session_hook'

# On Windows the installed helper's path starts with a drive letter. These run everywhere, because only the
# text of the command matters.
class SessionHookWindowsTest < Minitest::Test
  START = 'update-check --session-start'
  HELPER = 'C:/Users/me/.claude/skills/shaka/scripts/shaka'
  COMMAND = "#{HELPER} #{START}".freeze
  OLD = 'D:/old/.agents/skills/shaka/scripts/shaka update-check --session-start'
  MINE = { 'type' => 'command', 'command' => 'C:/tools/mine.cmd' }.freeze

  def setup = @home = Dir.mktmpdir('shaka-hook-windows')
  def teardown = FileUtils.remove_entry(@home)

  def test_reinstalling_for_claude_code_keeps_one_hook
    assert_match(/\ASet /, claude.apply(true))
    assert_nil claude.apply(true)
    assert_equal [group(COMMAND)], read(claude_path).dig('hooks', 'SessionStart')
  end

  def test_reinstalling_for_antigravity_keeps_one_hook
    assert_match(/\ASet /, antigravity.apply(true))
    assert_nil antigravity.apply(true)
    assert_equal({ 'shaka-update-check' => { 'SessionStart' => [entry(COMMAND)] } }, read(antigravity_path))
  end

  def test_one_claude_code_reinstall_replaces_every_earlier_duplicate
    write(claude_path, claude_duplicates)
    assert_match(/\ASet /, claude.apply(true))
    assert_equal claude_settings(*user_groups, group(COMMAND)), read(claude_path)
  end

  def test_opting_out_of_claude_code_removes_every_duplicate_and_no_user_hook
    write(claude_path, claude_duplicates)
    assert_match(/\ARemoved /, claude.apply(false))
    assert_equal claude_settings(*user_groups), read(claude_path)
  end

  def test_one_antigravity_reinstall_replaces_every_earlier_duplicate
    write(antigravity_path, antigravity_hooks(OLD, COMMAND, COMMAND))
    assert_match(/\ASet /, antigravity.apply(true))
    assert_equal antigravity_hooks(COMMAND), read(antigravity_path)
  end

  def test_opting_out_of_antigravity_removes_every_duplicate_and_no_user_hook
    write(antigravity_path, antigravity_hooks(OLD, COMMAND, COMMAND))
    assert_match(/\ARemoved /, antigravity.apply(false))
    assert_equal antigravity_hooks, read(antigravity_path)
  end

  # Shaka writes only the startup matcher, but its exact command is its own wherever it sits, so opting out
  # turns every copy off. The maintainer chose this on #1629.
  def test_reinstalling_moves_shakas_command_from_another_matcher_to_startup
    write(claude_path, claude_settings(resume(entry(OLD), MINE)))
    assert_match(/\ASet /, claude.apply(true))
    assert_equal claude_settings(resume(MINE), group(COMMAND)), read(claude_path)
  end

  # Even the current command: left under resume alone, a new chat would get no reminder.
  def test_reinstalling_moves_shakas_current_command_from_another_matcher_to_startup
    write(claude_path, claude_settings(resume(entry(COMMAND), MINE)))
    assert_match(/\ASet /, claude.apply(true))
    assert_equal claude_settings(resume(MINE), group(COMMAND)), read(claude_path)
    assert_nil claude.apply(true)
  end

  def test_opting_out_removes_shakas_command_under_another_matcher
    write(claude_path, claude_settings(resume(entry(OLD), MINE)))
    assert_match(/\ARemoved /, claude.apply(false))
    assert_equal claude_settings(resume(MINE)), read(claude_path)
  end

  def test_a_home_folder_with_a_space_keeps_one_hook
    hook = Shaka::Install::SessionHook.new('C:/Users/Ann Lee/.claude/skills/shaka/scripts/shaka', home: @home)
    hook.apply(true)
    assert_nil hook.apply(true)
    assert_match(/\ARemoved /, hook.apply(false))
    assert_empty read(claude_path)
  end

  def test_user_commands_that_resemble_the_windows_hook_are_not_shaka_hooks
    ["echo #{COMMAND}", "#{COMMAND} -v", "#{HELPER} update-check", "#{HELPER}.cmd #{START}", "cmd /c #{COMMAND}",
     "C:skills/shaka/scripts/shaka #{START}", "CD:/a/skills/shaka/scripts/shaka #{START}",
     "a/C:/skills/shaka/scripts/shaka #{START}", "skills/shaka/scripts/shaka #{START}"]
      .each { |command| refute Shaka::Install::SessionHook.owned?('command' => command), command }
  end

  private

  def claude = Shaka::Install::SessionHook.new(HELPER, home: @home)
  def antigravity = Shaka::Install::SessionHook.new(HELPER, home: @home, agent: 'antigravity')
  def claude_path = File.join(@home, '.claude/settings.json')
  def antigravity_path = File.join(@home, '.gemini/config/hooks.json')
  def entry(command) = { 'type' => 'command', 'command' => command }
  def group(command) = { 'matcher' => 'startup', 'hooks' => [entry(command)] }
  def resume(*hooks) = { 'matcher' => 'resume', 'hooks' => hooks }

  # Repeated installs left one group each; the first also holds a hook the user added to it.
  def claude_duplicates
    shared = group(OLD).merge('hooks' => [entry(OLD), MINE])
    claude_settings(shared, group(COMMAND), { 'hooks' => [MINE] }, group(COMMAND))
  end

  # What those settings hold without Shaka's entries: everything the user wrote.
  def user_groups = [group(OLD).merge('hooks' => [MINE]), { 'hooks' => [MINE] }]

  def claude_settings(*starts)
    { 'model' => 'opus', 'hooks' => { 'SessionStart' => starts, 'Stop' => [{ 'hooks' => [MINE] }] } }
  end

  def antigravity_hooks(*commands)
    { 'mine' => { 'SessionStart' => [MINE] },
      'shaka-update-check' => { 'SessionStart' => [MINE, *commands.map { entry(it) }] } }
  end

  def read(path) = JSON.parse(File.read(path))

  def write(path, value)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, JSON.generate(value))
  end
end
