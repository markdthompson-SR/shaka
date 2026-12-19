# frozen_string_literal: true

require_relative 'antigravity_install_support'
require 'shaka/install/release_checkout'

# Verifies an update of an Antigravity installation that shares ~/.agents/skills with Codex. It has its own
# file so the Windows check can run it: .github/windows/product_tests.rb lists whole files.
class AntigravityInstallUpdateTest < Minitest::Test
  include AntigravityInstallSupport

  def setup
    super
    @checkout = registered_clone
  end

  def test_install_shares_agents_skills_with_codex_without_duplicates_and_updates
    registered('--repository', @remote, '--agent', 'antigravity', '--agent', 'codex')
    assert_shared_install
    assert_equal 1, registered('--status').scan('  link ').size
    publish_updated_skill
    assert_includes registered('--update'), 'Verified Shaka installation'
    assert_equal 'updated skill', File.read(File.join(skill_link, 'SKILL.md'))
    assert_equal [helper_command], shaka_commands
  end

  private

  # The checkout a person registers, cloned with the installer's own options. On Windows those keep stored
  # line endings; without them Git for Windows converts the revision an update stages, and the installer
  # refuses it as differing from the checkout revision. The update is published from the fixture's source
  # checkout, so the updated skill reaches this one only when the update advances it.
  def registered_clone
    checkout = File.join(@directory, 'registered')
    git('clone', '-q', *Shaka::Install::ReleaseCheckout.clone_config, @remote, checkout)
    File.realpath(checkout)
  end

  def registered(*) = installed('--directory', @checkout, *)

  def assert_shared_install
    assert_equal File.join(@checkout, 'skills/shaka'), File.readlink(skill_link)
    targets = JSON.parse(File.read(File.join(@checkout, '.git/shaka-install.json'))).fetch('targets')
    assert_equal 1, targets.size
    assert_equal [helper_command], shaka_commands
  end

  def publish_updated_skill
    File.write(File.join(@source, 'SKILL.md'), 'updated skill')
    commit_source
    git('-C', @root, 'push', '-q', 'origin', 'main')
  end
end
