# frozen_string_literal: true

require_relative 'install_support'
require_relative 'support/git_template_fixture'

module OfficialInstallSupport
  include InstallTestSupport

  def setup
    assign_paths
    @root = File.dirname(@source, 2)
    @remote = File.join(@directory, 'remote.git')
    materialize_official_template(official_template_key)
  end

  private

  def official_template_key = :official_install

  def materialize_official_template(key)
    @official_template = fetch_official_template(key)
    GitTemplateFixture.copy(File.join(@official_template, 'source'), @root)
    GitTemplateFixture.copy(File.join(@official_template, 'remote.git'), @remote)
    GitTemplateFixture.rewrite_git_config(@root, { File.join(@official_template, 'remote.git') => @remote })
  end

  def reset_to_official_template(key)
    FileUtils.rm_rf([@root, @remote])
    materialize_official_template(key)
  end

  def fetch_official_template(key)
    GitTemplateFixture.fetch(key) { |dir| build_official_template(dir, full_skill: key == :official_full_skill) }
  end

  def build_official_template(dir, full_skill:)
    source = populate_official_template_source(dir, full_skill:)
    remote = File.join(dir, 'remote.git')
    GitTemplateFixture.run_git(nil, 'init', '--bare', '-q', remote)
    GitTemplateFixture.run_git(remote, 'symbolic-ref', 'HEAD', 'refs/heads/main')
    init_official_template_git(source, remote)
    [source, remote].each { |repo| GitTemplateFixture.repack(repo) }
  end

  def populate_official_template_source(dir, full_skill:)
    saved = [@directory, @source, @rct_source, @installer, @trial_installer, @skills_dir, @destination,
             @rct_destination, @home]
    assign_paths(dir)
    FileUtils.mkdir_p([@source, @rct_source, File.dirname(@installer)])
    populate_template_files(full_skill:)
    File.dirname(@source, 2)
  ensure
    @directory, @source, @rct_source, @installer, @trial_installer, @skills_dir, @destination,
      @rct_destination, @home = saved
  end

  def populate_template_files(full_skill:)
    copy_installer
    write_skills
    return unless full_skill

    FileUtils.rm_rf(@source)
    FileUtils.cp_r(File.expand_path('../skills/shaka', __dir__), @source)
  end

  def init_official_template_git(source, remote)
    GitTemplateFixture.run_git(nil, 'init', '-q', '-b', 'main', source)
    GitTemplateFixture.run_git(source, 'remote', 'add', 'origin', remote)
    GitTemplateFixture.run_git(source, 'add', '.')
    GitTemplateFixture.run_git(source, '-c', 'user.name=Test', '-c', 'user.email=test@example.com',
                               'commit', '-qm', 'fixture')
    GitTemplateFixture.run_git(source, 'push', '-qu', 'origin', 'main')
  end

  def official_install
    output, status = invoke('--directory', @root, '--repository', @remote, '--skills-dir', @skills_dir)
    assert_predicate status, :success?, output
  end

  def invoke(*)
    Open3.capture2e({ 'HOME' => @home }, RbConfig.ruby, @installer, *)
  end

  def commit_source
    git('-C', @root, 'add', '.')
    git('-C', @root, '-c', 'user.name=Test', '-c', 'user.email=test@example.com', 'commit', '-qm', 'fixture')
  end

  # Where the source checkout, each host's skills folder, and the settings are; the source is not configuration.
  def assert_location_summary(output, source, folders)
    revision = git('-C', source, 'rev-parse', '--short=7', 'HEAD').strip
    assert_includes output, "Source checkout: #{source} at #{revision} (Shaka source, not configuration)\n" \
                            "Skills folders: #{folders.join(', ')}\n" \
                            "Settings: each project's .agents/shaka/ and ~/.agents/trusted-github-actors.yml\n"
  end

  # A symlink with mode 0777, as Linux reports every symlink; macOS can set that mode, Linux cannot change it.
  def loose_symlink(target, link)
    File.symlink(target, link)
    begin
      File.lchmod(0o777, link)
    rescue NotImplementedError, Errno::ENOTSUP
      nil
    end
  end

  def assert_refusal(message)
    output, status = invoke('--update')
    refute_predicate status, :success?
    assert_includes output, message
  end
end
