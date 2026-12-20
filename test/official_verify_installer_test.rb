# frozen_string_literal: true

require_relative 'install_scenario_support'

# Verifying another checkout never prints a command built from it: a person confirms the installation first.
class OfficialVerifyInstallerTest < Minitest::Test
  include InstallScenarioSupport
  include InstallRefusalSteps

  # The repair would link skills wherever the target's record says, so a person confirms the record first.
  def test_a_missing_link_or_ruby_asks_for_confirmation_before_the_repair
    target = registered_target
    [-> { File.unlink(File.join(@home, '.claude/skills/shaka')) },
     -> { File.write(File.join(target, '.git/shaka-ruby'), "/missing/ruby\n") }].each do |damage|
      damage.call
      assert_repair_confirmation(refusal(@root, '--directory', target, '--verify'), target)
      installer(@root, '--directory', target)
      installer(@root, '--directory', target, '--verify')
    end
  end

  def test_a_pull_asks_for_confirmation_before_it_is_recorded
    target = registered_target
    pull(target)
    assert_repair_confirmation(refusal(@root, '--directory', target, '--verify'), target, ' and --update')
    installer(@root, '--directory', target, '--update')
    installer(@root, '--directory', target, '--verify')
  end

  def test_a_development_warning_prints_no_installer
    target = registered_target
    git('-C', target, 'branch', 'extra')
    assert_confirmation(installer(@root, '--directory', target, '--verify'), target)
  end

  # Following the printed words moves the confirmed installation, even when another one owns a standard host link.
  def test_an_old_settings_location_is_taken_over_without_moving_another_installation
    old_location_install('--skills-dir', @skills_dir)
    target = registered_target
    assert_confirmation(refusal(@root, '--directory', old_path, '--verify'), old_path)
    FileUtils.mkdir_p(File.join(default_path, 'in-use'))
    moved = File.join(@directory, 'moved')
    installer(@root, '--directory', moved, '--take-over', '--skills-dir', @skills_dir)
    assert_linked(moved, @destination)
    assert_linked(target, File.join(@home, '.claude/skills/shaka'))
  end

  private

  def registered_target
    clone_to(File.join(@directory, 'target')).tap do |target|
      run_install(target, '--directory', target, '--repository', @remote, '--agent', 'claude')
    end
  end

  def assert_repair_confirmation(output, target, flags = '')
    step = output[/Next: .*/]
    assert_includes step, 'a person must confirm that they made this Shaka installation and that its record ' \
                          'names the skills folders they expect; then run this installer with --directory for ' \
                          "this checkout#{flags}"
    refute_includes step, File.realpath(target)
    refute_match(%r{/bin/install|scripts/shaka}, output)
  end

  def assert_linked(root, link)
    assert_equal File.realpath(File.join(root, 'skills/shaka')), File.realpath(link)
  end

  def assert_confirmation(output, target)
    step = output[/Next: .*/]
    assert_includes step, 'a person must confirm that they made this Shaka installation'
    assert_includes step, "for a new folder (#{default_path} unless it is in use), --take-over, and --skills-dir"
    refute_includes step, File.realpath(target)
    refute_includes output, File.join(File.realpath(target), 'bin/install')
  end
end
