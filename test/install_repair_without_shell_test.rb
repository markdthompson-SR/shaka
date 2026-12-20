# frozen_string_literal: true

require_relative 'official_install_support'

# On Windows `install --repair` runs its steps with no shell; the hosted product check strips Unix tools
# from PATH and fails if sh.exe remains. Elsewhere repair runs through sh, so these run only on Windows.
class InstallRepairWithoutShellTest < Minitest::Test
  include OfficialInstallSupport

  def setup
    super
    skip 'Off Windows, repair runs its steps through sh' unless Shaka::ExecutableFile.windows?
  end

  def test_a_missing_link_comes_back_through_the_installer
    install_for_codex
    File.unlink(skill_link)
    assert_includes repaired, 'Repairing B9'
    assert_equal File.realpath(@source), File.realpath(skill_link)
  end

  def test_a_link_to_nothing_points_at_its_owner_again
    install_for_codex
    File.unlink(skill_link)
    File.symlink(File.join(@directory, 'gone/skills/shaka'), skill_link)
    assert_includes repaired, 'ln -sfn'
    assert_equal File.realpath(@source), File.realpath(skill_link)
  end

  # Windows reads git_dir as GIT_DIR. Status and repair ignore it, so it neither hides the missing link
  # behind a refused checkout nor sends repair to another repository.
  def test_a_lowercase_git_variable_changes_nothing_status_and_repair_read
    install_for_codex
    File.unlink(skill_link)
    assert_includes repaired('git_dir' => File.join(@directory, 'absent')), 'Repairing B9'
    assert_equal File.realpath(@source), File.realpath(skill_link)
  end

  def test_a_removed_ruby_is_recorded_with_the_ruby_running_repair
    install_for_codex
    record = File.join(@root, '.git/shaka-ruby')
    File.unlink(record)
    assert_includes installed('--status'), 'with the Ruby 3.4 or later you want recorded'
    assert_includes repaired, 'Repairing B8'
    assert_equal File.realpath(RbConfig.ruby), File.read(record).strip
  end

  private

  def install_for_codex = installed('--directory', @root, '--repository', @remote, '--agent', 'codex')

  def repaired(environment = {}) = installed('--repair', environment:)

  def installed(*, environment: {})
    invoke(*, environment:).tap { |output, status| assert_predicate status, :success?, output }.first
  end

  def invoke(*, environment: {})
    Open3.capture2e({ 'HOME' => @home, **environment }, RbConfig.ruby, @installer, *)
  end

  def skill_link = File.join(@home, '.agents/skills/shaka')
end
