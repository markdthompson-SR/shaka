# frozen_string_literal: true

require 'open3'
require 'rbconfig'
require_relative 'doctor_companion_skills_support'

# A folder or plugin record doctor cannot read degrades the check; it never raises or reads as healthy.
class DoctorCompanionSkillsFaultsTest < Minitest::Test
  include CompanionSkillsSupport

  def test_a_bad_plugin_path_still_checks_the_other_plugins
    skill('.claude/skills/review')
    plugin('bad', skills: [], install: "/bad\u0000path")
    plugin('pack', skills: %w[review])
    text = report
    assert_includes text, 'bad plugin skills not read'
    assert_includes text, 'review (~/.claude/skills, pack plugin)'
  end

  def test_a_malformed_plugin_record_still_checks_the_other_plugins
    skill('.claude/skills/review')
    plugin('pack', skills: %w[review])
    malformed_records
    text = report
    assert_includes text, 'early plugin skills not read: key not found: "installPath"'
    assert_includes text, 'empty plugin skills not read'
    assert_includes text, 'review (~/.claude/skills, pack plugin)'
  end

  def test_an_unreadable_skill_is_named_not_dropped
    skill('.claude/skills/review')
    plugin('pack', skills: %w[review])
    @locked = File.join(@home, '.claude/skills/review')
    File.chmod(0o000, @locked)
    skip 'this account reads unreadable folders' if File.readable?(@locked)

    assert_includes report, '~/.claude/skills/review not read: Permission denied'
  end

  def test_a_relative_plugin_path_is_named_not_followed
    plugin('pack', skills: [], install: 'relative/pack')
    assert_includes report, 'pack plugin skills not read: installPath relative/pack is not absolute'
  end

  def test_an_unexpected_plugin_file_shape_is_not_called_healthy
    write('.claude/plugins/installed_plugins.json', JSON.generate('plugins' => []))
    assert_includes report, 'Claude Code plugin skills not read: plugins is not a JSON object'
    write('.claude/settings.json', JSON.generate('enabledPlugins' => 'pack@market'))
    assert_includes report, 'Claude Code plugin skills not read: enabledPlugins is not a JSON object'
  end

  def test_a_plugin_record_of_the_wrong_shape_is_named
    plugin('pack', skills: [])
    update('.claude/plugins/installed_plugins.json', 'plugins') { |all| all.merge('pack@market' => ['user']) }
    assert_includes report, 'pack plugin skills not read: record is not a list of objects'
  end

  def test_a_link_into_an_unreadable_folder_is_not_called_broken
    @locked = File.join(@home, 'locked')
    FileUtils.mkdir_p(File.join(@locked, 'skill'))
    FileUtils.mkdir_p(File.join(@home, '.agents/skills'))
    File.symlink(File.join(@locked, 'skill'), File.join(@home, '.agents/skills/skill'))
    File.chmod(0o000, @locked)
    skip 'this account reads unreadable folders' if File.readable?(@locked)

    text = report
    assert_includes text, '~/.agents/skills/skill not read: Permission denied'
    refute_includes text, 'point nowhere'
  end

  def test_an_unreadable_folder_keeps_the_other_results
    FileUtils.mkdir_p(File.join(@home, '.cursor/skills'))
    File.symlink(File.join(@home, 'missing'), File.join(@home, '.cursor/skills/gone'))
    @locked = File.join(@home, '.agents/skills')
    FileUtils.mkdir_p(@locked)
    File.chmod(0o000, @locked)
    skip 'this account reads unreadable folders' if File.readable?(@locked)

    text = report
    assert_includes text, '~/.agents/skills not read'
    assert_includes text, '~/.cursor/skills/gone'
  end

  def test_unreadable_plugin_settings_are_reported_not_raised
    write('.claude/plugins/installed_plugins.json', '{not json')
    text = report
    assert_includes text, '[DEGRADED] Companion skills — Claude Code plugin skills not read'
    refute_includes text, '[FAILED]'
  end

  def test_unreachable_plugin_settings_are_not_called_healthy
    skill('.claude/skills/review')
    plugin('pack', skills: %w[review])
    @locked = File.join(@home, '.claude/plugins')
    File.chmod(0o000, @locked)
    skip 'this account reads unreadable folders' if File.readable?(@locked)

    assert_includes report, '[DEGRADED] Companion skills — Claude Code plugin skills not read: Permission denied'
  end

  def test_a_missing_home_is_reported_not_raised
    assert_includes doctor(home: nil).first, '[DEGRADED] Companion skills — not checked: no home directory'
  end

  # A child process, so the empty HOME never reaches the other tests running in this one.
  def test_an_empty_home_resolves_to_no_home
    skip 'Windows Ruby falls back to USERPROFILE when HOME is empty' if Gem.win_platform?

    lib = File.expand_path('../skills/shaka/lib', __dir__)
    out, status = Open3.capture2({ 'HOME' => '' }, RbConfig.ruby, "-I#{lib}", '-rshaka/doctor',
                                 '-e', 'p Shaka::Doctor::System.home', chdir: @home)
    assert_predicate status, :success?
    assert_equal "nil\n", out
  end

  private

  # Records read before the valid one: one without installPath, one that is null.
  def malformed_records
    update('.claude/plugins/installed_plugins.json', 'plugins') do |all|
      { 'early@market' => [{ 'scope' => 'user' }], 'empty@market' => nil, **all }
    end
    enable = { 'early@market' => true, 'empty@market' => true }
    update('.claude/settings.json', 'enabledPlugins') { |all| all.merge(enable) }
  end
end
