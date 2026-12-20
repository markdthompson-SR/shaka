# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'open3'
require 'rbconfig'
require 'shellwords'
require 'tmpdir'
require_relative 'test_helper'
require_relative 'official_install_support'
require 'shaka/doctor/companion_skills'
require 'shaka/evidence/public_settings'
require 'shaka/install/status'
require 'shaka/publication/settings'
require 'shaka/update_check'

module AntigravityPluginTestSupport
  REPO_ROOT = File.expand_path('..', __dir__)

  private

  def with_temp_home
    Dir.mktmpdir do |dir|
      home = File.join(dir, 'home')
      FileUtils.mkdir_p(home, mode: 0o755)
      yield home, dir
    end
  end

  def create_minimal_plugin(home)
    plugin = File.join(home, '.gemini/config/plugins/shaka')
    FileUtils.mkdir_p(File.join(plugin, 'skills/shaka/scripts'))
    minimal_plugin_files.each { |rel, body| File.write(File.join(plugin, rel), body) }
    File.chmod(0o755, File.join(plugin, 'skills/shaka/scripts/shaka'))
    plugin
  end

  def minimal_plugin_files
    { 'plugin.json' => File.read(File.join(REPO_ROOT, 'plugin.json')),
      'skills/shaka/SKILL.md' => "# Shaka\n", 'skills/shaka/scripts/shaka' => "#!/bin/sh\n",
      'skills/shaka/scripts/shaka.rb' => "# frozen_string_literal: true\n" }
  end

  def copy_real_plugin(home)
    plugin = File.join(home, '.gemini/config/plugins/shaka')
    FileUtils.mkdir_p(plugin, mode: 0o755)
    FileUtils.cp(File.join(REPO_ROOT, 'plugin.json'), File.join(plugin, 'plugin.json'))
    %w[bin skills].each { |dir| FileUtils.cp_r(File.join(REPO_ROOT, dir), File.join(plugin, dir)) }
    plugin
  end

  def plugin_env(home, shaka_ruby: RbConfig.ruby)
    path = "#{File.dirname(RbConfig.ruby)}:#{ENV.fetch('PATH', '')}"
    { 'HOME' => home, 'SHAKA_RUBY' => shaka_ruby, 'PATH' => path, 'SHAKA_NOTICES' => 'off', 'LANG' => 'en_US.UTF-8' }
  end

  def run_plugin_helper(home, plugin, *, shaka_ruby: RbConfig.ruby)
    Open3.capture2e(plugin_env(home, shaka_ruby:), File.join(plugin, 'skills/shaka/scripts/shaka'), *)
  end

  def assert_legacy_launcher_uses_recorded_ruby(legacy)
    install_real_launcher(legacy)
    bad_bin = File.join(@home, 'bad-ruby-bin')
    FileUtils.mkdir_p(bad_bin)
    File.write(File.join(bad_bin, 'ruby'), "#!/bin/sh\nexit 99\n")
    File.chmod(0o755, File.join(bad_bin, 'ruby'))
    env = plugin_env(@home, shaka_ruby: nil).merge('PATH' => "#{bad_bin}:#{ENV.fetch('PATH', '')}")
    assert_legacy_missing_ruby_refuses(legacy, env)
    out, status = Open3.capture2e(env, File.join(legacy, 'skills/shaka/scripts/shaka'), 'install', '--status', '--json')
    assert_predicate status, :success?, out
    JSON.parse(out)
  end

  def assert_legacy_missing_ruby_refuses(legacy, env)
    ruby_file = File.join(legacy, '.git/shaka-ruby')
    saved = File.read(ruby_file)
    File.write(ruby_file, "/nonexistent/legacy-ruby\n")
    out, status = Open3.capture2e(env, File.join(legacy, 'skills/shaka/scripts/shaka'), 'install', '--status')
    refute_predicate status, :success?
    assert_includes out, 'installation Ruby is unavailable'
  ensure
    File.write(ruby_file, saved) if saved
  end

  def install_real_launcher(root)
    FileUtils.cp(File.join(REPO_ROOT, 'plugin.json'), root)
    FileUtils.cp(File.join(REPO_ROOT, 'skills/shaka/scripts/shaka'), File.join(root, 'skills/shaka/scripts/shaka'))
    entry = "require_relative '../lib/shaka/install/command'\n" \
            "exit Shaka::Install::Command.new(File.expand_path('../../..', __dir__)).run(ARGV.drop(1))\n"
    File.write(File.join(root, 'skills/shaka/scripts/shaka.rb'), entry)
  end

  def assert_unreadable_runtime_subtree_fails(plugin, home)
    return if Process.uid.zero?

    subtree = File.join(plugin, 'skills/shaka/lib/shaka/install')
    FileUtils.mkdir_p(subtree)
    File.chmod(0o000, subtree)
    assert_raises(Errno::EACCES) { Shaka::Install::AntigravityPluginVerification.verify!(plugin, home:) }
    assert_equal 'B12', Shaka::Install::Status.new(source: plugin, home:).call['state']
  ensure
    File.chmod(0o755, subtree) if subtree && File.exist?(subtree)
  end
end

module AntigravityPluginTestAssertions
  private

  def assert_doctor_and_status_agree_enabled_b12(plugin, home)
    report = Shaka::Install::Status.new(source: plugin, home:).call
    assert_equal ['B12', true], [report['state'], report.dig('inventory', 'antigravity_plugin', 'enabled')]
    assert_includes Shaka::Install::AntigravityPlugin.coexistence_note(home:), 'loads Shaka twice'
    assert_equal 'degraded', Shaka::Doctor::CompanionSkills.new(home:).call[:status]
  end

  def assert_missing_entry_overrides_config_remedy(plugin, home)
    assert_includes Shaka::Install::Status.new(source: plugin, home:).call['decision'], 'config.json'
    entry = File.join(plugin, 'skills/shaka/scripts/shaka.rb')
    saved = File.read(entry)
    File.unlink(entry)
    assert_includes Shaka::Install::Status.new(source: plugin, home:).call['decision'],
                    Shaka::Install::AntigravityPlugin::REINSTALL_HINT
  ensure
    File.write(entry, saved) if saved
  end

  def assert_malformed_config_redacts_unrelated_values(plugin, home)
    File.write(File.join(home, '.gemini/config/config.json'), '{"secret":"UNRELATED_CONFIG_MARKER", broken}')
    report = Shaka::Install::Status.new(source: plugin, home:).call
    err = assert_raises(ArgumentError) { Shaka::Install::AntigravityPluginVerification.verify!(plugin, home:) }
    note = Shaka::Install::AntigravityPlugin.coexistence_note(home:)
    assert_equal 'B12', report['state']
    [report['detail'], err.message, note].each { |text| refute_includes text, 'UNRELATED_CONFIG_MARKER' }
  end

  def assert_symlinked_skills_alias_prints_coexistence_note
    with_temp_home do |home|
      create_minimal_plugin(home)
      custom = File.join(home, 'custom-skills')
      FileUtils.mkdir_p([custom, File.join(home, '.gemini/config')])
      File.symlink(custom, File.join(home, '.gemini/config/skills'))
      out, status = Open3.capture2e(plugin_env(home), RbConfig.ruby, File.join(@root, 'bin/install'), '--directory',
                                    File.join(home, '.local/share/shaka/source'), '--repository', @remote,
                                    '--skills-dir', custom)
      assert_equal [true, true], [status.success?, out.include?('Antigravity loads Shaka twice')]
    end
  end

  def assert_non_executable_helper_rejected(plugin, home)
    helper = File.join(plugin, 'skills/shaka/scripts/shaka')
    File.chmod(0o644, helper)
    assert_includes assert_raises(ArgumentError) { verify_plugin(plugin, home) }.message, 'not executable'
    File.chmod(0o4755, helper)
    err = assert_raises(Shaka::Install::AntigravityPluginVerification::UnsafeEntry) { verify_plugin(plugin, home) }
    assert_includes err.message, 'special permission bits'
    File.chmod(0o755, helper)
    assert_unreadable_runtime_subtree_fails(plugin, home)
  end

  def assert_missing_skill_and_tower_duplicate(plugin, home)
    FileUtils.mkdir_p([File.join(plugin, 'skills/mct-antigravity'), File.join(home, '.agents/skills/mct-antigravity')])
    File.write(File.join(plugin, 'skills/mct-antigravity/SKILL.md'), "# MCT\n")
    File.write(File.join(home, '.agents/skills/mct-antigravity/SKILL.md'), "# MCT\n")
    assert_equal 'B12', Shaka::Install::Status.new(source: plugin, home:).call['state']
    File.unlink(File.join(plugin, 'skills/shaka/SKILL.md'))
    refute_includes Shaka::Install::AntigravityPlugin.coexistence_note(home:), 'loads Shaka twice'
  end

  def move_registered_checkout_under_plugins
    checkout = File.join(@home, '.local/share/shaka/source')
    assert_predicate install_default_checkout('claude')[1], :success?
    legacy = File.join(@home, '.gemini/config/plugins/shaka')
    FileUtils.rm_rf(legacy)
    File.rename(checkout, legacy)
    record = File.join(legacy, '.git/shaka-install.json')
    File.write(record, JSON.generate(JSON.parse(File.read(record)).merge('directory' => File.realpath(legacy))))
    legacy
  end

  def assert_retired_checkout_clears_after_removal(legacy, source)
    post = Shaka::Install::Status.new(source:, home: @home).call
    assert_equal %w[B12 attention], post.values_at('state', 'severity')
    assert post.dig('inventory', 'antigravity_plugin', 'retired_checkout')
    assert_includes Shaka::Install::StatusText.render(post), 'retired checkout with plugin.json'
    FileUtils.rm_rf(legacy)
    clean = Shaka::Install::Status.new(source:, home: @home).call
    assert_equal ['ok', nil], [clean['severity'], clean.dig('inventory', 'antigravity_plugin')]
  end
end

class AntigravityPluginManifestTest < Minitest::Test
  include AntigravityPluginTestSupport

  GITHUB_UPDATE = 'agy plugin install https://github.com/shakacode/shaka'

  def test_root_manifest_matches_contract_and_ships_no_hooks_file
    manifest = JSON.parse(File.read(File.join(REPO_ROOT, 'plugin.json')))
    assert_equal({ 'name' => 'shaka', 'version' => Shaka::VERSION }, manifest.slice('name', 'version'))
    refute_empty manifest['description'].to_s.strip
    refute_path_exists File.join(REPO_ROOT, 'hooks.json')
  end

  def test_healthy_plugin_identity_and_update_check
    with_temp_home do |home|
      plugin = create_minimal_plugin(home)
      identity = Shaka::Doctor::InstallationIdentity.read(root: plugin, home:)
      assert_equal ['antigravity_plugin', Shaka::VERSION], [identity.dig('source', 'kind'), identity['version']]
      update = Shaka::UpdateCheck.new(source: identity['source'], branch: 'main', helper: '/h').result
      assert_equal %w[custom antigravity_plugin], update.values_at('status', 'reason')
      assert_includes update['guidance'], GITHUB_UPDATE
      assert_includes update['guidance'], 'repeat the original install command'
    end
  end

  def test_public_settings_display_plugin_source
    assert_equal 'antigravity_plugin',
                 Shaka::Evidence::PublicSettings.safe('installation.source', 'antigravity_plugin')
    assert_equal 'Antigravity plugin', Shaka::PublicationSettings::INSTALLATIONS['antigravity_plugin']
  end

  def test_healthy_plugin_status_leaves_source_selection_to_the_user
    with_temp_home do |home|
      copy_real_plugin(home)
      report = Shaka::Install::Status.new(source: REPO_ROOT, home:).call
      assert_equal 'A10', report['state']
      assert_nil report['next_command']
      assert_includes report['decision'], GITHUB_UPDATE
      assert_includes report['decision'], 'repeat the original install command'
    end
  end

  def test_plugin_session_start_returns_noop_even_with_copied_git_record
    with_temp_home do |home|
      plugin = create_minimal_plugin(home)
      FileUtils.mkdir_p(File.join(plugin, '.git'))
      File.write(File.join(plugin, '.git/shaka-install.json'), '{"directory":"/other"}')
      out = StringIO.new
      assert_equal 0, Shaka::StartupNotice.session_start(output: out, home:, root: plugin, format: :antigravity)
      assert_equal "{}\n", out.string
      assert_nil Shaka::StartupNotice.new(home:, root: plugin, command: 'doctor').line
    end
  end

  # Runs with SHAKA_RUBY unset on a clean bundle and verifies copied/partial checkout records fail verification.
  def test_clean_plugin_uses_path_ruby_and_rejects_copied_install_records
    with_temp_home do |home|
      plugin = copy_real_plugin(home)
      out, status = run_plugin_helper(home, plugin, 'install', '--verify', shaka_ruby: nil)
      assert_predicate status, :success?, out
      out, status = run_plugin_helper(home, plugin, 'install', '--update', shaka_ruby: nil)
      refute_predicate status, :success?
      assert_includes out, "Next: For an official GitHub install, run `#{GITHUB_UPDATE}`"
      assert_includes out, 'repeat the original install command'
      assert_copied_checkout_records_rejected(plugin, home)
    end
  end

  def test_missing_entry_point_and_unsafe_tower_skill_fail_verify_and_status
    with_temp_home do |home|
      plugin = copy_real_plugin(home)
      assert_missing_file_fails(plugin, home, 'skills/shaka/scripts/shaka.rb', 'shaka.rb')
      tower = File.join(plugin, 'skills/mct-antigravity/SKILL.md')
      File.chmod(0o664, tower)
      assert_raises(Shaka::Install::DirectorySafety::Unsafe) { Shaka::Install::AntigravityPluginVerification.verify!(plugin, home:) }
      assert_equal 'B10', Shaka::Install::Status.new(source: REPO_ROOT, home:).call['state']
    end
  end

  private

  def assert_missing_file_fails(plugin, home, relative, expected_text)
    full = File.join(plugin, relative)
    backup = File.read(full)
    File.unlink(full)
    err = assert_raises(ArgumentError) { Shaka::Install::AntigravityPluginVerification.verify!(plugin, home:) }
    assert_includes err.message, expected_text
    report = Shaka::Install::Status.new(source: REPO_ROOT, home:).call
    assert_equal 'B12', report['state']
    assert_includes report['detail'], expected_text
  ensure
    File.write(full, backup) if backup
  end

  def assert_copied_checkout_records_rejected(plugin, home)
    FileUtils.mkdir_p(File.join(plugin, '.git'))
    record = File.join(plugin, '.git/shaka-install.json')
    copied_checkout_payloads(File.realpath(plugin)).each do |payload|
      File.write(record, JSON.generate(payload))
      err = assert_raises(ArgumentError) { Shaka::Install::AntigravityPluginVerification.verify!(plugin, home:) }
      assert_includes err.message, 'copied checkout record'
      assert_equal 'B12', Shaka::Install::Status.new(source: REPO_ROOT, home:).call['state']
    end
  end

  def copied_checkout_payloads(real)
    [{ 'directory' => real }, { 'schema_version' => 1, 'directory' => real, 'targets' => [] },
     { 'schema_version' => 1, 'directory' => real, 'repository' => 'https://x/y.git',
       'revision' => 'a' * 40, 'branch' => 'main', 'targets' => [{ 'directory' => "/tmp/a\u0000b" }] }]
  end
end

class AntigravityPluginSafetyTest < Minitest::Test
  include AntigravityPluginTestSupport
  include AntigravityPluginTestAssertions

  def test_rejects_symlinked_plugin_root_and_writable_descendant_dir
    with_temp_home do |home, dir|
      real_dir = File.join(dir, 'outside')
      FileUtils.mkdir_p([real_dir, File.join(home, '.gemini/config/plugins')])
      target = File.join(home, '.gemini/config/plugins/shaka')
      File.symlink(real_dir, target)
      assert_includes assert_raises(ArgumentError) { verify_plugin(target, home) }.message, 'non-symlinked directory'
      File.unlink(target)
      assert_writable_scripts_reports_b10(home)
    end
  end

  def test_bad_version_fails_verify_while_matching_doctor_enablement
    with_temp_home do |home|
      plugin = create_minimal_plugin(home)
      ['bad version!', 'banana'].each do |bad_version|
        File.write(File.join(plugin, 'plugin.json'), JSON.generate('name' => 'shaka', 'version' => bad_version))
        assert_raises(ArgumentError) { verify_plugin(plugin, home) }
        identity = Shaka::Doctor::InstallationIdentity.read(root: plugin, home:)
        assert_equal %w[antigravity_plugin UNKNOWN], [identity.dig('source', 'kind'), identity['version']]
      end
      assert_bad_version_matches_doctor_enablement(plugin, home)
    end
  end

  def test_config_enablement_matches_companion_skills
    with_temp_home do |home|
      plugin = create_minimal_plugin(home)
      assert_null_config_degrades_both(plugin, home)
      assert_malformed_config_redacts_unrelated_values(plugin, home)
      assert_missing_entry_overrides_config_remedy(plugin, home)
      assert_unreadable_config_degrades(plugin, home)
      assert_fifo_config_does_not_hang(plugin, home)
      assert_manifest_disabled_and_config_override(plugin, home)
    end
  end

  private

  def verify_plugin(plugin, home) = Shaka::Install::AntigravityPluginVerification.verify!(plugin, home:)

  def assert_writable_scripts_reports_b10(home)
    plugin = create_minimal_plugin(home)
    assert_non_executable_helper_rejected(plugin, home)
    File.chmod(0o775, File.join(plugin, 'skills/shaka/scripts'))
    assert_includes assert_raises(Shaka::Install::DirectorySafety::Unsafe) { verify_plugin(plugin, home) }.step,
                    'chmod go-w'
    report = Shaka::Install::Status.new(source: plugin, home:).call
    assert_equal 'B10', report['state']
    assert_includes report['next_command'], 'chmod go-w'
  end

  def assert_bad_version_matches_doctor_enablement(plugin, home)
    FileUtils.mkdir_p(File.join(home, '.agents/skills/shaka'))
    File.write(File.join(home, '.agents/skills/shaka/SKILL.md'), "# Shaka\n")
    assert_doctor_and_status_agree_enabled_b12(plugin, home)
    target = File.join(home, 'external-manifest.json')
    File.write(target, File.read(File.join(REPO_ROOT, 'plugin.json')))
    File.unlink(File.join(plugin, 'plugin.json'))
    File.symlink(target, File.join(plugin, 'plugin.json'))
    assert_doctor_and_status_agree_enabled_b12(plugin, home)
  end

  def assert_null_config_degrades_both(plugin, home)
    ['{"plugins":null}', '{"plugins":{"shaka":null}}'].each do |json|
      File.write(File.join(home, '.gemini/config/config.json'), json)
      report = Shaka::Install::Status.new(source: plugin, home:).call
      assert_equal %w[B12 attention], report.values_at('state', 'severity')
      assert_includes Shaka::Install::StatusText.render(report), 'enablement unknown'
      assert_equal 'degraded', Shaka::Doctor::CompanionSkills.new(home:).call[:status]
      assert_includes Shaka::Install::AntigravityPlugin.coexistence_note(home:), 'could not be read'
    end
  end

  def assert_unreadable_config_degrades(plugin, home)
    return if Process.uid.zero?

    config = File.join(home, '.gemini/config/config.json')
    File.chmod(0o000, config)
    assert_equal 'B12', Shaka::Install::Status.new(source: plugin, home:).call['state']
  ensure
    File.chmod(0o644, config) if config && File.exist?(config)
  end

  def assert_fifo_config_does_not_hang(plugin, home)
    return unless File.respond_to?(:mkfifo)

    config = File.join(home, '.gemini/config/config.json')
    File.unlink(config)
    File.mkfifo(config)
    assert_equal 'B12', Shaka::Install::Status.new(source: plugin, home:).call['state']
    assert_raises(ArgumentError) { verify_plugin(plugin, home) }
    assert_includes Shaka::Install::AntigravityPlugin.coexistence_note(home:), 'could not be read'
  end

  def assert_manifest_disabled_and_config_override(plugin, home)
    config = File.join(home, '.gemini/config/config.json')
    File.unlink(config)
    File.write(File.join(plugin, 'plugin.json'), '{"name":"shaka","version":"1.0.0","disabled":true}')
    report = Shaka::Install::Status.new(source: plugin, home:).call
    assert_equal 'B12', report['state']
    assert_includes report['detail'], 'plugin.json'
    File.write(config, '{"plugins":{"shaka":{"enabled":true}}}')
    assert_equal 'A10', Shaka::Install::Status.new(source: plugin, home:).call['state']
  end
end

class AntigravityPluginCoexistenceTest < Minitest::Test
  include AntigravityPluginTestSupport
  include AntigravityPluginTestAssertions
  include OfficialInstallSupport

  def test_refuses_bin_install_under_plugins_and_verify_never_executes_plugin
    target = File.join(@home, '.gemini/config/plugins/custom-checkout')
    out, status = run_checkout_install('--directory', target, '--agent', 'antigravity')
    refute_predicate status, :success?
    assert_includes out, 'Antigravity keeps plugins'
    assert_verify_does_not_execute_plugin
  end

  def test_symlinked_plugin_does_not_hijack_registered_checkout_maintenance
    checkout = install_checkout_and_symlink_plugin
    %w[--verify --update].each do |flag|
      out, status = Open3.capture2e(plugin_env(@home), RbConfig.ruby, File.join(checkout, 'bin/install'), flag)
      assert_predicate status, :success?, out
      assert_includes out, 'Verified Shaka installation:'
    end
    bad_out, bad_status = run_checkout_install('--directory', File.join(@home, '.gemini/config/plugins/shaka'),
                                               '--verify')
    refute_predicate bad_status, :success?
    assert_includes bad_out, 'non-symlinked directory'
  end

  def test_enabled_plugin_with_default_checkout_flags_duplicate_and_prints_note
    plugin = create_minimal_plugin(@home)
    out, status = run_checkout_install('--directory', File.join(@home, '.local/share/shaka/source'),
                                       '--repository', @remote)
    assert_predicate status, :success?, out
    assert_includes out, 'Antigravity loads Shaka twice'
    assert_equal 'B12', status_report(plugin)['state']
    check = Shaka::Doctor::CompanionSkills.new(home: @home).call
    assert_equal 'degraded', check[:status]
    assert_includes check[:summary], 'Antigravity loads'
    assert_symlinked_skills_alias_prints_coexistence_note
  end

  def test_disabled_plugin_and_damaged_plugin_beside_checkouts
    plugin = create_minimal_plugin(@home)
    File.write(File.join(@home, '.gemini/config/config.json'), '{"plugins":{"shaka":{"enabled":false}}}')
    out, status = install_default_checkout('antigravity')
    assert_predicate status, :success?, out
    assert_includes out, '(disabled)'
    assert_equal %w[ok healthy], [status_report(plugin)['severity'], companion_status]
    assert_missing_manifest_unknown_enablement(plugin)
  end

  def assert_missing_manifest_unknown_enablement(plugin)
    File.unlink(File.join(plugin, 'plugin.json'))
    [nil, '{"plugins":{"shaka":{"enabled":true}}}'].each do |cfg|
      path = File.join(@home, '.gemini/config/config.json')
      cfg ? File.write(path, cfg) : FileUtils.rm_f(path)
      damaged = status_report(File.join(@home, '.local/share/shaka/source'))
      assert_equal 'B12', damaged['state']
      assert_includes Shaka::Install::StatusText.render(damaged), 'enablement unknown'
      refute_includes Shaka::Install::AntigravityPlugin.coexistence_note(home: @home), 'loads Shaka twice'
    end
  end

  def test_duplicate_in_antigravity_skills_dir_and_legacy_checkout_under_plugins
    plugin = create_minimal_plugin(@home)
    FileUtils.mkdir_p(File.join(@home, '.gemini/config/skills/shaka'))
    File.write(File.join(@home, '.gemini/config/skills/shaka/SKILL.md'), "# Shaka\n")
    assert_equal %w[B12 degraded], [status_report(plugin)['state'], companion_status]
    with_temp_home { |home| assert_missing_skill_and_tower_duplicate(create_minimal_plugin(home), home) }
    assert_legacy_checkout_under_plugins_gets_take_over
  end

  private

  def assert_legacy_checkout_under_plugins_gets_take_over
    legacy = move_registered_checkout_under_plugins
    report = assert_legacy_launcher_uses_recorded_ruby(legacy)
    assert_equal 'E1', report['state']
    assert_includes report['next_command'], '--take-over'
    out, status = Open3.capture2e(plugin_env(@home), 'sh', '-c', report['next_command'])
    assert_predicate status, :success?, out
    assert_retired_checkout_clears_after_removal(legacy, File.join(@home, '.local/share/shaka/source'))
  end

  def companion_status = Shaka::Doctor::CompanionSkills.new(home: @home).call[:status]

  def status_report(source) = Shaka::Install::Status.new(source:, home: @home).call

  def install_checkout_and_symlink_plugin
    checkout = File.join(@home, '.local/share/shaka/source')
    assert_predicate install_default_checkout('claude')[1], :success?
    FileUtils.mkdir_p(File.join(@home, '.gemini/config/plugins'))
    File.symlink(checkout, File.join(@home, '.gemini/config/plugins/shaka'))
    checkout
  end

  def assert_verify_does_not_execute_plugin
    plugin = create_minimal_plugin(@home)
    marker = File.join(@home, 'plugin-executed')
    File.write(File.join(plugin, 'skills/shaka/scripts/shaka'), "#!/bin/sh\ntouch '#{marker}'\n")
    File.chmod(0o755, File.join(plugin, 'skills/shaka/scripts/shaka'))
    out, status = run_checkout_install('--directory', plugin, '--verify')
    assert_predicate status, :success?, out
    refute_path_exists marker
  end

  def run_checkout_install(*) = Open3.capture2e(plugin_env(@home), RbConfig.ruby, File.join(@root, 'bin/install'), *)

  def install_default_checkout(agent)
    run_checkout_install('--directory', File.join(@home, '.local/share/shaka/source'), '--repository', @remote,
                         '--agent', agent)
  end
end

# A bundle can carry a checkout record that names its own path, so the refusal never prints the bundle's installer.
class AntigravityPluginCraftedRecordTest < Minitest::Test
  include AntigravityPluginTestSupport
  include AntigravityPluginTestAssertions
  include OfficialInstallSupport

  def setup
    super
    @plugin = create_minimal_plugin(@home)
    @marker = File.join(@home, 'bundle-ran')
    @default = File.join(@home, '.local/share/shaka/source')
    @link = File.join(@home, '.claude/skills/shaka')
    write_bundle_record
  end

  def test_the_refusal_prints_no_installer_whatever_occupies_the_default_location
    verify_bundle
    FileUtils.mkdir_p(File.dirname(@default))
    File.symlink(@plugin, @default)
    verify_bundle
    File.unlink(@default)
    assert_predicate install_default_checkout('claude').last, :success?
    verify_bundle
  end

  def test_a_confirmed_legacy_checkout_is_still_taken_over
    legacy = link_legacy_checkout
    verify_bundle(legacy)
    output, status = run_installer('--directory', @default, '--take-over', '--skills-dir', File.dirname(@link))
    assert_predicate status, :success?, output
    assert_equal File.realpath(File.join(@default, 'skills/shaka')), File.realpath(@link)
  end

  private

  def verify_bundle(target = @plugin)
    output, status = run_installer('--directory', target, '--verify')
    refute_predicate status, :success?
    assert_includes output, 'Next: a person must confirm that they made this Shaka installation'
    refute_match(%r{/bin/install}, output)
    refute_path_exists @marker
  end

  def run_installer(*) = Open3.capture2e(plugin_env(@home), RbConfig.ruby, File.join(@root, 'bin/install'), *)

  # The recorded skills folder sits in the bundle and links back to it, as a checkout's own links would.
  def write_bundle_record
    folder = File.join(@plugin, 'folder')
    FileUtils.mkdir_p([folder, File.join(@plugin, '.git'), File.join(@plugin, 'bin')])
    File.symlink(File.join(@plugin, 'skills/shaka'), File.join(folder, 'shaka'))
    File.write(File.join(@plugin, 'bin/install'), "#!/bin/sh\ntouch #{Shellwords.escape(@marker)}\n", perm: 0o755)
    record = { 'schema_version' => 1, 'directory' => File.realpath(@plugin), 'repository' => @remote,
               'revision' => '0' * 40, 'branch' => 'main',
               'targets' => [{ 'directory' => folder, 'names' => ['shaka'] }] }
    File.write(File.join(@plugin, '.git/shaka-install.json'), JSON.generate(record))
  end

  def link_legacy_checkout
    legacy = move_registered_checkout_under_plugins
    File.unlink(@link)
    File.symlink(File.join(File.realpath(legacy), 'skills/shaka'), @link)
    legacy
  end

  def install_default_checkout(agent)
    run_installer('--directory', @default, '--repository', @remote, '--agent', agent)
  end
end

class AntigravityPluginVersionTest < Minitest::Test
  include AntigravityPluginTestSupport

  # Published evidence shows only the release spellings Shaka uses, so other valid versions stay redacted.
  ACCEPTED = { '1.2.3' => '1.2.3', '1.2.3-rc.1' => '1.2.3-rc.1', '1.2.3+build.7' => 'REDACTED',
               '1.2.3-0a.x-y+build.007' => 'REDACTED' }.freeze
  REJECTED = ['01.2.3', '1.2.3.4', '1.2.3-rc.01', '1.2.3-', '1.2.3+a+b', "1.2.3\n", '1.0.0.rc.1'].freeze

  def test_semver_versions_verify_and_reach_doctor_unchanged
    ACCEPTED.each do |version, published|
      output, success, identity = inspect_version(version)
      assert success, "#{version}: #{output}"
      assert_includes output, "(#{version})"
      assert_equal [version, published], [identity, public_version(identity)]
    end
  end

  def test_other_versions_are_refused_and_unknown_to_doctor
    REJECTED.each do |version|
      output, success, identity = inspect_version(version)
      refute success, version
      assert_includes output, 'plugin.json version is missing or invalid'
      assert_equal %w[UNKNOWN UNKNOWN], [identity, public_version(identity)]
    end
  end

  private

  def inspect_version(version)
    with_temp_home do |home|
      plugin = create_minimal_plugin(home)
      File.write(File.join(plugin, 'plugin.json'), JSON.generate('name' => 'shaka', 'version' => version))
      output, status = Open3.capture2e(plugin_env(home), RbConfig.ruby, File.join(REPO_ROOT, 'bin/install'),
                                       '--directory', plugin, '--verify')
      [output, status.success?, Shaka::Doctor::InstallationIdentity.read(root: plugin, home:)['version']]
    end
  end

  def public_version(version) = Shaka::Evidence::PublicSettings.safe('installation.version', version)
end

class AntigravityRetiredCheckoutTest < Minitest::Test
  include AntigravityPluginTestSupport
  include OfficialInstallSupport

  def test_post_take_over_retired_checkout_with_manifest_warns_in_status_and_doctor
    legacy = migrate_legacy_antigravity_checkout('shaka')
    assert_retired_duplicate_in_status_and_doctor(legacy)
    assert_retired_disabled_and_malformed_states(legacy)
    File.unlink(File.join(legacy, 'plugin.json'))
    assert_both_healthy_without_manifest
  end

  def test_retired_legacy_checkout_under_custom_plugin_subdir_warns_in_status_and_doctor
    legacy = migrate_legacy_antigravity_checkout('custom-checkout')
    report = status_report
    assert_equal %w[B12 attention], report.values_at('state', 'severity')
    assert_equal File.realpath(legacy), report['location']
    assert_includes report['decision'], 'Delete or move'
    assert_includes Shaka::Install::AntigravityPlugin.coexistence_note(home: @home), 'Delete or move'
    assert_equal 'degraded', companion_check[:status]
    FileUtils.rm_rf(legacy)
    assert_both_healthy_without_manifest
  end

  private

  def migrate_legacy_antigravity_checkout(subdir)
    default = File.join(@home, '.local/share/shaka/source')
    assert_predicate run_install('--directory', default, '--repository', @remote, '--agent', 'antigravity').last,
                     :success?
    legacy = move_to_plugins(default, subdir)
    out, status = run_install('--directory', default, '--take-over')
    assert_predicate status, :success?, out
    assert_includes out, 'Antigravity loads Shaka twice'
    assert_includes out, 'Delete or move'
    legacy
  end

  def move_to_plugins(checkout, subdir)
    legacy = File.join(@home, '.gemini/config/plugins', subdir)
    FileUtils.mkdir_p(File.dirname(legacy))
    File.rename(checkout, legacy)
    FileUtils.cp(File.join(REPO_ROOT, 'plugin.json'), File.join(legacy, 'plugin.json'))
    rewrite_legacy_checkout_record(legacy)
    legacy
  end

  def rewrite_legacy_checkout_record(legacy)
    real = File.realpath(legacy)
    record = File.join(legacy, '.git/shaka-install.json')
    File.write(record, JSON.generate(JSON.parse(File.read(record)).merge('directory' => real)))
    link = File.join(@home, '.agents/skills/shaka')
    File.unlink(link)
    File.symlink(File.join(real, 'skills/shaka'), link)
  end

  def assert_retired_duplicate_in_status_and_doctor(legacy)
    report = status_report
    assert_equal %w[B12 attention], report.values_at('state', 'severity')
    assert_includes report['detail'], 'loads Shaka twice'
    assert_includes report['decision'], "Delete or move #{File.realpath(legacy)}"
    assert_equal [true, true], report.dig('inventory', 'antigravity_plugin').values_at('retired_checkout', 'enabled')
    check = companion_check
    assert_equal 'degraded', check[:status]
    assert_includes check[:summary], 'Antigravity loads 1 skill name(s) twice: shaka (~/.agents/skills, shaka plugin)'
  end

  def assert_retired_disabled_and_malformed_states(legacy)
    config = File.join(@home, '.gemini/config/config.json')
    File.write(config, '{"plugins":{"shaka":{"enabled":false}}}')
    assert_retired_disabled_state
    FileUtils.rm_f(config)
    File.write(File.join(legacy, 'plugin.json'), '{"secret":"RETIRED_SECRET", broken}')
    assert_malformed_retired_manifest_redacted
  end

  def assert_retired_disabled_state
    report = status_report
    assert_equal ['B12', false], [report['state'], report.dig('inventory', 'antigravity_plugin', 'enabled')]
    assert_includes report['detail'], 'disabled in Antigravity'
    assert_includes Shaka::Install::AntigravityPlugin.coexistence_note(home: @home), '(disabled)'
    assert_equal 'healthy', companion_check[:status]
  end

  def assert_malformed_retired_manifest_redacted
    report = status_report
    check = companion_check
    note = Shaka::Install::AntigravityPlugin.coexistence_note(home: @home)
    assert_equal %w[B12 degraded], [report['state'], check[:status]]
    [report['detail'], check[:summary], note].each { |text| refute_includes text, 'RETIRED_SECRET' }
  end

  def assert_both_healthy_without_manifest
    report = status_report
    assert_equal 'ok', report['severity']
    assert_nil report.dig('inventory', 'antigravity_plugin')
    assert_equal 'healthy', companion_check[:status]
  end

  def run_install(*) = Open3.capture2e(plugin_env(@home), RbConfig.ruby, File.join(@root, 'bin/install'), *)

  def status_report
    Shaka::Install::Status.new(source: File.join(@home, '.local/share/shaka/source'), home: @home).call
  end

  def companion_check = Shaka::Doctor::CompanionSkills.new(home: @home).call
end
