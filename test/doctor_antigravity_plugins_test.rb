# frozen_string_literal: true

require_relative 'doctor_companion_skills_support'

# Doctor detects duplicate Antigravity skills across ~/.gemini/config/skills, ~/.agents/skills,
# and enabled plugins under ~/.gemini/config/plugins, plus broken skill links in those paths.
class DoctorAntigravityPluginsTest < Minitest::Test
  include CompanionSkillsSupport

  def test_folder_skill_repeated_by_an_enabled_plugin_is_reported
    skill('.agents/skills/review')
    antigravity_plugin('cloudflare', skills: %w[review other])
    text = report
    assert_includes text, '[DEGRADED] Companion skills — Antigravity loads 1 skill name(s) twice: ' \
                          'review (~/.agents/skills, cloudflare plugin)'
    assert_includes text, 'Keep one copy of each duplicated skill'
  end

  def test_duplicate_across_gemini_and_agents_skill_folders_is_reported
    skill('.gemini/config/skills/review')
    skill('.agents/skills/review')
    assert_includes report, '[DEGRADED] Companion skills — Antigravity loads 1 skill name(s) twice: ' \
                            'review (~/.gemini/config/skills, ~/.agents/skills)'
  end

  def test_duplicate_across_two_enabled_plugins_is_reported
    antigravity_plugin('alpha', skills: %w[review])
    antigravity_plugin('beta', skills: %w[review])
    assert_includes report, 'Antigravity loads 1 skill name(s) twice: review (alpha plugin, beta plugin)'
  end

  def test_plugin_enablement_rules_respect_config_override
    skill('.agents/skills/review')
    skill('.gemini/config/skills/deploy')
    antigravity_plugin('shipped-off', skills: %w[review], disabled: true)
    antigravity_plugin('user-off', skills: %w[deploy], enabled: false)
    antigravity_plugin('re-enabled', skills: %w[deploy], disabled: true, enabled: true)
    update('.gemini/config/config.json', 'plugins') { |all| all.merge('swarm' => { 'enabled' => true }) }
    text = report
    assert_includes text, 'Antigravity loads 1 skill name(s) twice: deploy (~/.gemini/config/skills, re-enabled plugin)'
    refute_includes text, 'shipped-off'
    refute_includes text, 'user-off'
  end

  def test_plugin_without_enabled_key_in_config_defaults_to_manifest
    skill('.agents/skills/review')
    antigravity_plugin('cloudflare', skills: %w[review])
    antigravity_plugin('off-pack', skills: %w[review], disabled: true)
    update('.gemini/config/config.json', 'plugins') do |all|
      all.merge('cloudflare' => { 'installedFrom' => { 'id' => 'cloudflare' } },
                'off-pack' => { 'installedFrom' => { 'id' => 'off-pack' } })
    end
    text = report
    assert_includes text, 'Antigravity loads 1 skill name(s) twice: review (~/.agents/skills, cloudflare plugin)'
    refute_includes text, 'off-pack'
  end

  def test_broken_links_in_skills_and_enabled_plugins_are_reported_and_left_in_place
    antigravity_plugin('pack', skills: %w[good])
    antigravity_plugin('off', skills: %w[good], enabled: false)
    folder_link = broken_link('.gemini/config/skills/gone')
    plugin_link = broken_link('.gemini/config/plugins/pack/skills/missing-skill')
    broken_link('.gemini/config/plugins/off/skills/ignored')
    text = report
    assert_includes text, '2 skill link(s) point nowhere: ' \
                          '~/.gemini/config/skills/gone, ~/.gemini/config/plugins/pack/skills/missing-skill'
    refute_includes text, 'ignored'
    assert File.symlink?(folder_link) && File.symlink?(plugin_link)
  end

  def test_broken_skills_folder_link_in_enabled_plugin_is_reported
    antigravity_plugin('pack', skills: [])
    broken_link('.gemini/config/plugins/pack/skills')
    assert_includes report, '1 skill link(s) point nowhere: ~/.gemini/config/plugins/pack/skills'
  end

  def test_non_directory_skills_entry_or_link_is_reported_degraded
    antigravity_plugin('linked', skills: [])
    antigravity_plugin('regular', skills: [])
    write('target.txt', 'not a folder')
    write('.gemini/config/plugins/regular/skills', 'not a folder')
    File.symlink(File.join(@home, 'target.txt'), File.join(@home, '.gemini/config/plugins/linked/skills'))
    text = report
    assert_includes text, '~/.gemini/config/plugins/linked/skills not read: not a directory'
    assert_includes text, '~/.gemini/config/plugins/regular/skills not read: not a directory'
  end

  def test_stray_file_and_manifestless_dir_in_plugins_folder_are_ignored
    skill('.agents/skills/review')
    write('.gemini/config/plugins/README.md', 'notes')
    antigravity_plugin('old-copy', skills: %w[review], manifest: false)
    antigravity_plugin('pack', skills: %w[other])
    assert_includes report, '[HEALTHY] Companion skills — no duplicate names or broken links in 2 skill folder(s)'
  end

  def test_claude_and_antigravity_duplicates_are_reported_separately
    skill('.claude/skills/review')
    plugin('claude-pack', skills: %w[review])
    skill('.agents/skills/deploy')
    antigravity_plugin('agy-pack', skills: %w[deploy])
    text = report
    assert_includes text, 'Claude Code loads 1 skill name(s) twice: review (~/.claude/skills, claude-pack plugin)'
    assert_includes text, 'Antigravity loads 1 skill name(s) twice: deploy (~/.agents/skills, agy-pack plugin)'
  end
end

# Unreadable or malformed Antigravity plugin configs degrade the check rather than raising.
class DoctorAntigravityPluginsFaultsTest < Minitest::Test
  include CompanionSkillsSupport

  def test_malformed_antigravity_config_is_reported_without_leaking_contents
    antigravity_plugin('pack', skills: %w[review])
    write('.gemini/config/config.json', '{secret_marker_123')
    text = report
    assert_includes text, '[DEGRADED] Companion skills — Antigravity plugin skills not read: ' \
                          '~/.gemini/config/config.json is not valid JSON'
    refute_includes text, 'secret_marker_123'
    refute_includes text, '[FAILED]'
  end

  def test_malformed_antigravity_config_without_plugins_folder_stays_healthy
    write('.gemini/config/config.json', '{not json')
    assert_includes report, '[HEALTHY] Companion skills — no duplicate names or broken links in 0 skill folder(s)'
  end

  def test_regular_file_at_antigravity_config_dir_is_reported_degraded
    skip 'Windows reports a path under a regular file as missing, not as ENOTDIR' if Gem.win_platform?

    write('.gemini/config', 'not a directory')
    assert_includes report, '[DEGRADED] Companion skills — Antigravity plugin skills not read: Not a directory'
  end

  def test_unexpected_antigravity_config_shapes_are_not_called_healthy
    antigravity_plugin('pack', skills: %w[review])
    write('.gemini/config/config.json', JSON.generate('plugins' => []))
    assert_includes report, 'Antigravity plugin skills not read: plugins is not a JSON object'
    write('.gemini/config/config.json', JSON.generate([]))
    assert_includes report, 'Antigravity plugin skills not read: .gemini/config/config.json is not a JSON object'
  end

  def test_malformed_manifest_is_reported_even_when_config_overrides_enablement
    skill('.agents/skills/review')
    antigravity_plugin('on', skills: %w[review], enabled: true, manifest: false)
    antigravity_plugin('off', skills: %w[review], enabled: false, manifest: false)
    %w[on off].each { |name| write(".gemini/config/plugins/#{name}/plugin.json", "{manifest_secret_#{name}") }
    antigravity_plugin('good', skills: %w[review])
    text = report
    assert_includes text, 'on plugin skills not read: ~/.gemini/config/plugins/on/plugin.json is not valid JSON'
    assert_includes text, 'off plugin skills not read: ~/.gemini/config/plugins/off/plugin.json is not valid JSON'
    refute_includes text, 'manifest_secret_'
    assert_includes text, 'review (~/.agents/skills, good plugin)'
  end

  def test_broken_manifest_and_plugin_symlinks_are_reported_not_ignored
    antigravity_plugin('bad-manifest', skills: [], manifest: false)
    broken_link('.gemini/config/plugins/bad-manifest/plugin.json')
    broken_link('.gemini/config/plugins/gone-plugin')
    text = report
    assert_includes text, 'bad-manifest plugin skills not read'
    assert_includes text, '~/.gemini/config/plugins/gone-plugin not read'
  end

  def test_dangling_claude_settings_symlink_preserves_existing_healthy_behavior
    broken_link('.claude/settings.json')
    assert_includes report, '[HEALTHY] Companion skills'
  end

  def test_named_pipe_config_returns_degraded_without_blocking
    skip 'FIFO unsupported on this platform' unless File.respond_to?(:mkfifo)

    antigravity_plugin('pack', skills: %w[review])
    pipe = File.join(@home, '.gemini/config/config.json')
    File.mkfifo(pipe)
    assert_includes report, 'Antigravity plugin skills not read: ~/.gemini/config/config.json is not a regular file'
  rescue NotImplementedError
    skip 'FIFO unsupported on this platform'
  end

  def test_invalid_antigravity_plugin_flags_still_check_other_plugins
    skill('.agents/skills/review')
    antigravity_plugin('bad-config', skills: %w[other])
    antigravity_plugin('bad-manifest', skills: %w[other], disabled: 'yes', enabled: true)
    antigravity_plugin('good', skills: %w[review])
    update('.gemini/config/config.json', 'plugins') { |all| all.merge('bad-config' => { 'enabled' => 'yes' }) }
    text = report
    assert_includes text, 'bad-config plugin skills not read: plugins.bad-config.enabled is not a boolean'
    assert_includes text, 'bad-manifest plugin skills not read: disabled is not a boolean'
    assert_includes text, 'review (~/.agents/skills, good plugin)'
  end

  def test_unreadable_antigravity_config_is_reported_not_healthy
    antigravity_plugin('pack', skills: %w[review])
    write('.gemini/config/config.json', JSON.generate('plugins' => {}))
    @locked = File.join(@home, '.gemini/config/config.json')
    File.chmod(0o000, @locked)
    skip 'this account reads unreadable files' if File.readable?(@locked)

    assert_includes report, '[DEGRADED] Companion skills — Antigravity plugin skills not read: Permission denied'
  end

  def test_unreadable_antigravity_config_dir_is_reported_not_healthy
    antigravity_plugin('pack', skills: %w[review])
    @locked = File.join(@home, '.gemini/config')
    File.chmod(0o000, @locked)
    skip 'this account reads unreadable folders' if File.readable?(@locked)

    assert_includes report, '[DEGRADED] Companion skills — Antigravity plugin skills not read: Permission denied'
  end
end
