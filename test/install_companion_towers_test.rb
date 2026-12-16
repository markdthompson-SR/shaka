# frozen_string_literal: true

require_relative 'companion_towers_support'

class InstallCompanionTowersTest < Minitest::Test
  include CompanionTowersSupport

  def test_installs_both_tower_skills_beside_shaka
    output, status = install('--with-claude-towers')

    assert_predicate status, :success?, output
    %w[shaka mct-claude rct-claude].each { |name| assert_linked(name) }
  end

  def test_claude_towers_omit_other_hosts
    assert_predicate install('--with-claude-towers').last, :success?
    (SKILLS.keys - %w[shaka mct-claude rct-claude]).each { |name| refute_path_exists destination(name), name }
  end

  def test_codex_repository_tower_omits_master_and_other_hosts
    assert_predicate install('--with-rct').last, :success?
    (SKILLS.keys - %w[shaka rct]).each { |name| refute_path_exists destination(name), name }
  end

  def test_default_install_omits_every_tower
    assert_predicate install.last, :success?
    (SKILLS.keys - ['shaka']).each do |name|
      refute_path_exists destination(name), name
    end
  end

  # A partial install would leave one tower skill linked and the other silently missing.
  def test_preflight_refuses_before_linking_any_skill
    FileUtils.mkdir_p(destination('mct-claude'))
    marker = File.join(destination('mct-claude'), 'keep')
    File.write(marker, 'user content')

    refute_predicate install('--with-claude-towers').last, :success?
    refute_path_exists destination('shaka')
    assert_equal 'user content', File.read(marker)
  end

  def test_codex_master_is_independent_of_repository_and_other_host_towers
    output, status = install('--with-mct')
    assert_predicate status, :success?, output
    %w[shaka mct].each { |name| assert_linked(name) }
    (SKILLS.keys - %w[shaka mct]).each { |name| refute_path_exists destination(name), name }
  end

  def test_codex_towers_can_be_installed_together
    output, status = install('--with-rct', '--with-mct')
    assert_predicate status, :success?, output
    %w[shaka rct mct].each { |name| assert_linked(name) }
  end

  def test_master_conflict_preserves_user_files_before_linking
    FileUtils.mkdir_p(destination('mct'))
    marker = File.join(destination('mct'), 'keep')
    File.write(marker, 'user content')

    refute_predicate install('--with-mct').last, :success?
    refute_path_exists destination('shaka')
    assert_equal 'user content', File.read(marker)
  end

  def test_antigravity_towers_install_beside_shaka_without_other_host_towers
    output, status = install('--with-antigravity-towers')

    assert_predicate status, :success?, output
    %w[shaka mct-antigravity rct-antigravity].each { |name| assert_linked(name) }
    (SKILLS.keys - %w[shaka mct-antigravity rct-antigravity]).each { |name| refute_path_exists destination(name), name }
  end

  def test_antigravity_tower_conflict_preserves_user_files_before_linking
    FileUtils.mkdir_p(destination('mct-antigravity'))
    marker = File.join(destination('mct-antigravity'), 'keep')
    File.write(marker, 'user content')

    refute_predicate install('--with-antigravity-towers').last, :success?
    refute_path_exists destination('shaka')
    assert_equal 'user content', File.read(marker)
  end

  def test_antigravity_towers_refuse_missing_launcher_before_linking
    targets = %w[shaka mct-antigravity rct-antigravity]
    %w[scripts/antigravity-towers lib/shaka/hosts/antigravity_towers.rb
       lib/shaka/hosts/antigravity_towers/transcript.rb].each do |relative|
      assert_refused_without_entry(relative, targets)
    end
  end

  def test_legacy_shaka_only_managed_package_verifies_without_antigravity_launcher
    %w[scripts/antigravity-towers lib/shaka/hosts/antigravity_towers.rb
       lib/shaka/hosts/antigravity_towers/transcript.rb].each { |rel| File.unlink(File.join(source('shaka'), rel)) }
    output, status = install
    assert_predicate status, :success?, output
    package = File.dirname(File.readlink(destination('shaka')), 2)
    require 'shaka/install/package'
    require 'shaka/install/tree'
    tree = Shaka::Install::Tree.new(Shaka::Install::Package::ALLOWED)
    assert_equal package, Shaka::Install::Package.new(File.dirname(package), nil, [], tree).verify(package)
  end

  private

  def assert_refused_without_entry(relative, targets)
    path = File.join(source('shaka'), relative)
    saved = File.read(path)
    File.unlink(path)
    output, status = install('--with-antigravity-towers')
    refute_predicate status, :success?, relative
    assert_includes output, File.basename(relative)
    targets.each { |name| refute_path_exists destination(name), name }
  ensure
    File.write(path, saved)
    File.chmod(0o755, path) if relative.start_with?('scripts/')
  end
end
