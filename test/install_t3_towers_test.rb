# frozen_string_literal: true

require_relative 'official_install_support'
require_relative 'companion_towers_support'

class InstallT3TowersTest < Minitest::Test
  include OfficialInstallSupport

  TOWERS = %w[mct-t3 rct-t3].freeze

  def setup
    super
    TOWERS.each do |name|
      directory = File.join(@root, 'skills', name)
      FileUtils.mkdir_p(directory)
      File.write(File.join(directory, 'SKILL.md'), "Fixture for #{name}")
    end
    commit_source
    git('-C', @root, 'push', '-q', 'origin', 'main')
  end

  def test_install_links_both_skills_and_verify_detects_a_missing_link
    install_t3_towers
    assert_towers_linked
    assert_predicate invoke('--directory', @root, '--verify').last, :success?

    File.unlink(File.join(@skills_dir, 'rct-t3'))
    refute_predicate invoke('--directory', @root, '--verify').last, :success?
  end

  def test_reinstall_preserves_tower_selection
    official_install
    install_t3_towers
    output, status = invoke('--directory', @root)
    assert_predicate status, :success?, output
    assert_towers_linked
  end

  def test_settings_directory_refusal_preserves_the_tower_flag
    output, status = invoke('--directory', File.join(@home, '.agents/shaka'), '--agent', 'codex', '--with-t3-towers')
    refute_predicate status, :success?
    assert_includes output, 'Installation checkout is under'
    assert_includes output, '--with-t3-towers'
  end

  private

  def install_t3_towers
    output, status = invoke('--directory', @root, '--repository', @remote, '--skills-dir', @skills_dir,
                            '--with-t3-towers')
    assert_predicate status, :success?, output
  end

  def assert_towers_linked
    assert_equal %w[mct-t3 rct-t3 shaka], Dir.children(@skills_dir).reject { |name| name.start_with?('.') }.sort
    TOWERS.each do |name|
      path = File.join(@skills_dir, name)
      assert File.symlink?(path), name
      assert_equal File.realpath(File.join(@root, 'skills', name)), File.realpath(path)
      assert_equal "Fixture for #{name}", File.read(File.join(path, 'SKILL.md'))
    end
  end
end

class InstallT3TrialTowersTest < Minitest::Test
  include CompanionTowersSupport

  def test_t3_towers_link_without_the_antigravity_launcher
    install_t3_package
    names = %w[shaka mct-t3 rct-t3]
    names.each { |name| assert_linked(name) }
    (SKILLS.keys - names).each { |name| refute_path_exists destination(name), name }
  end

  def test_t3_package_verification_detects_a_missing_skill
    install_t3_package
    package = File.dirname(File.readlink(destination('shaka')), 2)
    verifier = package_verifier(package)
    assert_equal package, verifier.verify(package)

    File.unlink(File.join(destination('rct-t3'), 'SKILL.md'))
    assert_raises(ArgumentError) { verifier.verify(package) }
  end

  def test_gemspec_includes_both_t3_tower_skills
    spec = Gem::Specification.load(File.expand_path('../shaka.gemspec', __dir__))
    assert_includes spec.files, 'skills/mct-t3/SKILL.md'
    assert_includes spec.files, 'skills/rct-t3/SKILL.md'
  end

  private

  def install_t3_package
    File.unlink(File.join(source('shaka'), 'scripts/antigravity-towers'))
    output, status = install('--with-t3-towers')
    assert_predicate status, :success?, output
  end

  def package_verifier(path)
    require 'shaka/install/package'
    require 'shaka/install/tree'
    tree = Shaka::Install::Tree.new(Shaka::Install::Package::ALLOWED)
    Shaka::Install::Package.new(File.dirname(path), nil, [], tree)
  end
end
