# frozen_string_literal: true

require_relative 'release_install_support'

# Fixtures for installs whose Git settings would convert line endings on checkout.
module InstallLineEndingSupport
  include ReleaseInstallSupport

  # super first, so the inherited teardown has the directories it removes.
  def setup
    super
    skip 'Windows clones turn line-ending conversion off themselves' if Shaka::ExecutableFile.windows?
  end

  private

  # The fixture home's own file is the installer's global config, so neither the installer nor a test edit can
  # reach the developer's settings through an inherited GIT_CONFIG_GLOBAL.
  def gitconfig = File.join(FileUtils.mkdir_p(@home).first, '.gitconfig')

  def invoke(*) = Open3.capture2e({ 'HOME' => @home, 'GIT_CONFIG_GLOBAL' => gitconfig }, RbConfig.ruby, @installer, *)

  def add_setting(file, value) = File.write(file, "[core]\n\tautocrlf = #{value}\n", mode: 'a')

  # Does what the refusal says, in the file it names; --replace-all clears a file with several entries.
  def turn_off_named_file(output)
    file = output[/set core\.autocrlf to input or false in (.+), then rerun/, 1]
    assert file&.start_with?(File.join(File.realpath(@directory), '')), "outside the fixture: #{output}"
    git('config', '--file', file, '--replace-all', 'core.autocrlf', 'input')
  end

  def refused_update
    output, status = invoke('--update')
    refute_predicate status, :success?, output
    assert_includes output, "Found: core.autocrlf=true for #{File.realpath(@root)}"
    output
  end

  def assert_clone_refused(output, status)
    refute_predicate status, :success?, output
    assert_includes output, 'Installation would check out Shaka with Windows line endings'
    assert_includes output, 'Found: core.autocrlf=true for '
    assert_empty Dir.children(@installed), 'the refusal left files behind'
    refute_path_exists @destination
    output
  end

  def push_new_commit
    clone = File.join(@directory, 'upstream')
    git('clone', '-q', '--branch', 'main', @remote, clone)
    File.write(File.join(clone, 'NEW.md'), "new\n")
    git('-C', clone, 'add', '.')
    git('-C', clone, '-c', 'user.name=Test', '-c', 'user.email=test@example.com', 'commit', '-qm', 'next')
    git('-C', clone, 'push', '-q', 'origin', 'main')
  end
end
