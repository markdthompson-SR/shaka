# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../skills/shaka/lib/shaka/version'
require 'fileutils'
require 'rbconfig'
require 'json'

module InstallTestSupport
  def setup
    prepare_paths
    copy_installer
    write_skills
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  def installed_helper = shaka_command(File.join(@destination, 'scripts', 'shaka'))

  def install
    run_installer('--skills-dir', @skills_dir, '--with-rct')
  end

  def run_installer(*)
    Open3.capture2e({ 'HOME' => @home }, RbConfig.ruby, @trial_installer, *)
  end

  def git(*)
    output, status = Open3.capture2e('git', *)
    assert_predicate status, :success?, output
    output
  end

  def package_path
    File.dirname(File.readlink(@destination), 2)
  end

  def package_identity
    JSON.parse(File.read(File.join(package_path, '.shaka-install.json')))
  end

  def unrelated_parent_repository
    git('init', '-q', @directory)
    git('-C', @directory, 'config', 'remote.origin.url', 'https://example.com/unrelated.git')
  end

  private

  def prepare_paths
    assign_paths
    FileUtils.mkdir_p([@source, @rct_source, File.dirname(@installer)])
  end

  def assign_paths(directory = Dir.mktmpdir('workflows-install'))
    @directory = directory
    @source = File.join(@directory, 'source', 'skills', 'shaka')
    @rct_source = File.join(@directory, 'source', 'skills', 'rct')
    @installer = File.join(@directory, 'source', 'bin', 'install')
    @trial_installer = File.join(@directory, 'source', 'bin', 'trial-install')
    @skills_dir = File.join(@directory, 'isolated profile', 'skills')
    @destination = File.join(@skills_dir, 'shaka')
    @rct_destination = File.join(@skills_dir, 'rct')
    @home = File.join(@directory, 'home')
  end

  def copy_installer
    FileUtils.cp(File.expand_path('../bin/install', __dir__), @installer)
    FileUtils.cp(File.expand_path('support/trial_installer.rb', __dir__), @trial_installer)
    library = File.join(@source, 'lib', 'shaka')
    FileUtils.mkdir_p(library)
    copy_library(library)
  end

  def copy_library(library)
    %w[installer.rb ruby_requirement.rb executable_file.rb].each do |name|
      FileUtils.cp(File.expand_path("../skills/shaka/lib/shaka/#{name}", __dir__), library)
    end
    FileUtils.cp_r(File.expand_path('../skills/shaka/lib/shaka/install', __dir__), library)
  end

  def write_skills
    File.write(File.join(@source, 'SKILL.md'), 'version one')
    FileUtils.mkdir_p(File.join(@source, 'scripts'))
    File.write(File.join(@source, 'scripts/shaka'), "#!/usr/bin/env ruby\n")
    File.chmod(0o755, File.join(@source, 'scripts/shaka'))
    # Windows checks the helper by starting this entry point through Ruby instead of the launcher.
    File.write(File.join(@source, 'scripts/shaka.rb'), '')
    File.write(File.join(@source, 'lib/shaka/version.rb'), "module Shaka\n  VERSION = '0.1.0.pre.1'\nend\n")
    File.write(File.join(@rct_source, 'SKILL.md'), 'rct version one')
  end

  def replace_fixture_with_full_skill
    root = File.join(@directory, 'source')
    FileUtils.rm_rf(root)
    FileUtils.mkdir_p([File.dirname(@installer), File.dirname(@source)])
    FileUtils.cp(File.expand_path('../bin/install', __dir__), @installer)
    FileUtils.cp(File.expand_path('support/trial_installer.rb', __dir__), @trial_installer)
    FileUtils.cp_r(File.expand_path('../skills/shaka', __dir__), @source)
  end

  def assert_no_package_symlinks
    links = Dir.glob('**/*', base: package_path).select { |entry| File.symlink?(File.join(package_path, entry)) }
    assert_empty links
  end

  def assert_installed_doctor_works_from_second_worktree
    second_worktree = File.join(@directory, 'worktree-b')
    FileUtils.mkdir_p(second_worktree)
    output, status = Open3.capture2e(*installed_helper, 'doctor',
                                     '--installation-json', chdir: second_worktree)
    assert_predicate status, :success?, output
    identity = JSON.parse(output)
    assert_equal 'development', identity.fetch('source').fetch('kind')
    assert_equal Shaka::VERSION, identity.fetch('version')
    report, = Open3.capture2e(*installed_helper, 'doctor', chdir: second_worktree)
    assert_includes report, "installation #{identity.fetch('version')} · development base UNKNOWN content"
  end
end
