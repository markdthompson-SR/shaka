# frozen_string_literal: true

require_relative 'antigravity_plugin_test'

module AntigravityRetiredCheckoutSupport
  private

  def migrate_legacy_antigravity_checkout(subdir, agent: 'antigravity')
    default = File.join(@home, '.local/share/shaka/source')
    assert_predicate run_install('--directory', default, '--repository', @remote, '--agent', agent).last, :success?
    legacy = move_to_plugins(default, subdir, agent:)
    out, status = run_install('--directory', default, '--take-over')
    assert_predicate status, :success?, out
    [legacy, out]
  end

  def move_to_plugins(checkout, subdir, agent:)
    legacy = File.join(@home, '.gemini/config/plugins', subdir)
    FileUtils.mkdir_p(File.dirname(legacy))
    File.rename(checkout, legacy)
    FileUtils.cp(File.join(AntigravityPluginTestSupport::REPO_ROOT, 'plugin.json'), File.join(legacy, 'plugin.json'))
    rewrite_legacy_checkout_record(legacy, agent:)
    legacy
  end

  def rewrite_legacy_checkout_record(legacy, agent:)
    real = File.realpath(legacy)
    record = File.join(legacy, '.git/shaka-install.json')
    File.write(record, JSON.generate(JSON.parse(File.read(record)).merge('directory' => real)))
    link = File.join(@home, Shaka::Install::Locations::HOSTS.fetch(agent), 'shaka')
    File.unlink(link)
    File.symlink(File.join(real, 'skills/shaka'), link)
  end

  def create_retired_copy(source, subdir)
    target = File.join(@home, '.gemini/config/plugins', subdir)
    FileUtils.cp_r(source, target)
    real = File.realpath(target)
    retired = Dir.glob(File.join(target, '.git/shaka-install.retired-*.json')).first
    File.write(retired, JSON.generate(JSON.parse(File.read(retired)).merge('directory' => real)))
    target
  end

  def run_launcher_status
    default = File.join(@home, '.local/share/shaka/source')
    text, t_status = run_install('--directory', default, '--status')
    json_out, j_status = run_install('--directory', default, '--status', '--json')
    assert_equal [true, true], [t_status.success?, j_status.success?]
    [text, JSON.parse(json_out)]
  end

  def assert_both_healthy_without_manifest
    report = status_report
    assert_equal 'ok', report['severity']
    assert_nil report.dig('inventory', 'antigravity_plugin')
    assert_nil report.dig('inventory', 'retired_antigravity_checkouts')
    assert_equal 'healthy', companion_check[:status]
  end

  def assert_sections_show_secondary_retired(text, secondary_path)
    also_section, inventory_section = text.split("\nInventory:\n", 2)
    also_found = also_section.split("\nAlso found:\n", 2).last
    assert_includes also_found, secondary_path
    assert_includes also_found, 'outside ~/.gemini/config/plugins/'
    assert_includes also_found, 'confirming no local work remains'
    assert_includes inventory_section, "retired checkout with plugin.json #{secondary_path}"
  end

  def assert_retired_duplicate_in_status_and_doctor(legacy)
    report = status_report
    assert_equal %w[B12 attention], report.values_at('state', 'severity')
    assert_includes report['detail'], 'loads Shaka twice'
    assert_includes report['decision'], "Move #{File.realpath(legacy)} outside ~/.gemini/config/plugins/"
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

  def run_install(*) = Open3.capture2e(plugin_env(@home), RbConfig.ruby, File.join(@root, 'bin/install'), *)

  def status_report
    Shaka::Install::Status.new(source: File.join(@home, '.local/share/shaka/source'), home: @home).call
  end

  def companion_check = Shaka::Doctor::CompanionSkills.new(home: @home).call
end

class AntigravityRetiredCheckoutTest < Minitest::Test
  include AntigravityPluginTestSupport
  include OfficialInstallSupport
  include AntigravityRetiredCheckoutSupport

  def test_post_take_over_retired_checkout_with_manifest_warns_in_status_and_doctor
    legacy, out = migrate_legacy_antigravity_checkout('shaka')
    assert_includes out, 'Antigravity loads Shaka twice'
    assert_includes out, 'outside ~/.gemini/config/plugins/'
    assert_retired_duplicate_in_status_and_doctor(legacy)
    assert_retired_disabled_and_malformed_states(legacy)
    File.unlink(File.join(legacy, 'plugin.json'))
    assert_both_healthy_without_manifest
  end

  def test_claude_only_take_over_prints_retired_cleanup_note_without_duplicate_claim
    legacy, out = migrate_legacy_antigravity_checkout('shaka', agent: 'claude')
    assert_includes out, 'still contains plugin.json, so Antigravity still discovers it as a plugin'
    assert_includes out, 'outside ~/.gemini/config/plugins/'
    assert_includes out, 'confirming no local work remains'
    refute_includes out, 'loads Shaka twice'
    FileUtils.rm_rf(legacy)
    create_minimal_plugin(@home)
    assert_nil Shaka::Install::AntigravityPlugin.coexistence_note(home: @home, shared_antigravity_skills: false)
  end

  def test_null_manifest_degrades_status_verify_and_doctor
    plugin = create_minimal_plugin(@home)
    File.write(File.join(plugin, 'plugin.json'), 'null')
    assert_equal 'B12', Shaka::Install::Status.new(source: plugin, home: @home).call['state']
    assert_raises(ArgumentError) { Shaka::Install::AntigravityPluginVerification.verify!(plugin, home: @home) }
    check = companion_check
    assert_equal 'degraded', check[:status]
    assert_includes check[:summary], 'shaka plugin skills not read'
  end

  def test_renamed_retired_checkout_and_multiple_plugin_findings_surface_cleanup_guidance
    legacy, = migrate_legacy_antigravity_checkout('custom-checkout')
    renamed = assert_renamed_within_plugins_still_warns(legacy)
    assert_native_plus_retired_both_visible(renamed)
    assert_two_retired_checkouts_both_visible(renamed)
    assert_moving_outside_clears_warning_and_keeps_link(renamed)
  end

  private

  def assert_renamed_within_plugins_still_warns(legacy)
    renamed = File.join(@home, '.gemini/config/plugins/renamed-retired')
    File.rename(legacy, renamed)
    report = status_report
    assert_equal ['B12', 'attention', File.realpath(renamed)], report.values_at('state', 'severity', 'location')
    assert_includes report['decision'], 'outside ~/.gemini/config/plugins/'
    assert_includes report['decision'], 'confirming no local work remains'
    assert_includes Shaka::Install::AntigravityPlugin.coexistence_note(home: @home), 'renamed-retired'
    assert_equal 'degraded', companion_check[:status]
    renamed
  end

  def assert_native_plus_retired_both_visible(retired)
    native = create_minimal_plugin(@home)
    before = snapshot_state(retired)
    assert_paths_in_text_and_json(File.realpath(native), File.realpath(retired))
    assert_equal before, snapshot_state(retired)
    assert_coexistence_names_native_and_retired(File.basename(retired))
    FileUtils.rm_rf(native)
  end

  def assert_two_retired_checkouts_both_visible(retired)
    second = create_retired_copy(retired, 'shaka')
    assert_paths_in_text_and_json(File.realpath(second), File.realpath(retired))
    note = Shaka::Install::AntigravityPlugin.coexistence_note(home: @home)
    assert_includes note, 'plugins/shaka'
    assert_includes note, "plugins/#{File.basename(retired)}"
    FileUtils.rm_rf(second)
  end

  def assert_moving_outside_clears_warning_and_keeps_link(retired)
    link_before = File.realpath(File.join(@home, '.agents/skills/shaka'))
    File.rename(retired, File.join(@home, 'moved-outside-plugins'))
    assert_both_healthy_without_manifest
    assert_equal link_before, File.realpath(File.join(@home, '.agents/skills/shaka'))
  end

  def assert_paths_in_text_and_json(primary_path, secondary_path)
    text, json = run_launcher_status
    [primary_path, secondary_path].each do |path|
      assert(json['findings'].any? { |finding| finding['id'] == 'B12' && finding['location'] == path })
    end
    assert_includes text, "Where: #{primary_path}"
    assert_sections_show_secondary_retired(text, secondary_path)
  end

  def snapshot_state(retired)
    [Dir.children(File.join(retired, '.git')).sort, File.read(File.join(retired, 'plugin.json')),
     File.readlink(File.join(@home, '.agents/skills/shaka'))]
  end

  def assert_coexistence_names_native_and_retired(retired_name)
    config = File.join(@home, '.gemini/config/config.json')
    File.write(config, '{"plugins":{"shaka":{"enabled":false}}}')
    note = Shaka::Install::AntigravityPlugin.coexistence_note(home: @home)
    assert_includes note, '(disabled)'
    assert_includes note, retired_name
  ensure
    FileUtils.rm_f(config) if config
  end
end
