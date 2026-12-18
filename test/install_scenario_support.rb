# frozen_string_literal: true

require 'shellwords'
require_relative 'official_install_support'

# Runs the real installer and `install --status` against a fixture remote in a temporary HOME.
module InstallScenarioSupport
  include OfficialInstallSupport

  OFFICIAL = 'https://github.com/shakacode/shaka.git'
  ENVIRONMENT = { 'BASH_ENV' => nil, 'LANG' => 'en_US.UTF-8', 'LC_ALL' => 'en_US.UTF-8' }.freeze

  private

  def healthy(root) = { from: root, location: root, next: "#{helper(root)} install --update" }
  def problem(root, step = nil) = { from: root, location: root, next: step }

  # A clean clone of the fixture remote at the default path, registered as the official source.
  def default_install(*)
    root = clone_to(default_path)
    git('-C', root, 'remote', 'set-url', 'origin', OFFICIAL)
    run_install(root, '--directory', root, *)
    root
  end

  def default_path = File.join(@home, '.local/share/shaka/source')
  def old_path = File.join(@home, '.agents/shaka')

  # A registered checkout at the old default, ~/.agents/shaka, which the installer no longer creates:
  # install elsewhere, then move the checkout, its record, and its links there.
  def old_location_install(*)
    staging = clone_to(File.join(@directory, 'staging'))
    run_install(staging, '--directory', staging, '--repository', @remote, *)
    move_to_old_path(File.realpath(staging))
    old_path
  end

  def move_to_old_path(staging)
    FileUtils.mkdir_p(File.dirname(old_path))
    File.rename(staging, old_path)
    rewrite_record.fetch('targets').each { |target| relink(target, staging) }
  end

  def rewrite_record
    path = File.join(old_path, '.git/shaka-install.json')
    record = JSON.parse(File.read(path)).merge('directory' => File.realpath(old_path))
    File.write(path, JSON.pretty_generate(record))
    record
  end

  def clone_to(path)
    git('clone', '-q', @remote, path)
    path
  end

  def run_install(root, *)
    output, process = bin_install(root, *)
    assert_predicate process, :success?, output
  end

  # Every `bin/install` launch here goes through this; InProcessInstaller replaces it.
  def bin_install(...) = spawn_bin_install(...)

  def spawn_bin_install(root, *, env: {})
    Open3.capture2e(environment.merge(env), RbConfig.ruby, File.join(root, 'bin/install'), *)
  end

  # Runs the next command a status report names, after checking which state named it.
  def run_next(report, state)
    assert_equal state, report['state']
    output, process = Open3.capture2e(environment, 'sh', '-c', report['next_command'])
    assert_predicate process, :success?, output
  end

  def run_status(root, *) = bin_install(root, '--status', *)

  def status(root)
    output, process = run_status(root, '--json')
    assert_predicate process, :success?, output
    JSON.parse(output)
  end

  def environment = ENVIRONMENT.merge('HOME' => @home)

  def assert_one_next_step(report, expected)
    steps = report.values_at('next_command', 'decision').compact
    assert_equal 1, steps.size, "exactly one next command or decision: #{report.inspect}"
    return assert_nil report['next_command'], 'expected a decision for a person' if expected.nil?

    assert_includes report['next_command'].to_s, expected
    _output, syntax = Open3.capture2e('sh', '-n', '-c', report['next_command'])
    assert_predicate syntax, :success?, "next command is not valid shell: #{report['next_command']}"
  end

  def pull(root)
    commit(root, 'pulled')
    git('-C', root, 'push', '-q', @remote, 'HEAD:main')
    git('-C', root, 'fetch', '-q', @remote, '+main:refs/remotes/origin/main')
  end

  def commit(root, message, amend: false)
    File.write(File.join(root, 'skills/shaka/SKILL.md'), message)
    git('-C', root, 'add', '.')
    git('-C', root, '-c', 'user.name=Test', '-c', 'user.email=test@example.com', 'commit', '-q',
        *('--amend' if amend), '-m', message)
  end

  def helper(root) = Shellwords.escape(File.join(File.realpath(root), 'skills/shaka/scripts/shaka'))

  def canonical(path)
    return File.realpath(path) if File.exist?(path)

    File.join(canonical(File.dirname(path)), File.basename(path))
  end

  def relink(target, staging)
    target['names'].each do |name|
      link = File.join(target['directory'], name)
      next unless File.symlink?(link) && File.readlink(link).start_with?(staging)

      File.unlink(link)
      File.symlink(File.join(File.realpath(old_path), 'skills', name), link)
    end
  end

  def snapshot
    Dir.glob('**/*', File::FNM_DOTMATCH, base: @home).sort.to_h do |entry|
      path = File.join(@home, entry)
      [entry, File.symlink?(path) ? File.readlink(path) : File.lstat(path).then { |stat| [stat.mode, stat.mtime] }]
    end
  end
end

# Runs a status step in a shell, with the host folder's mode set for a failure the installer meets.
module InstallScenarioShell
  # Runs the block while the Claude skills folder has the given mode, which the installer may refuse.
  def with_host_mode(mode)
    host = File.join(@home, '.claude/skills')
    File.chmod(mode, host)
    yield
  ensure
    File.chmod(0o755, host)
  end

  def succeeds?(command) = Open3.capture2e(environment, 'sh', '-c', command).last.success?
end

# Runs the installer from a checkout and reads the next step its refusal ends with.
module InstallRefusalSteps
  private

  def installer(root, *)
    output, process = bin_install(root, *)
    assert_predicate process, :success?, output
    output
  end

  def refusal(root, *)
    output, process = bin_install(root, *)
    refute_predicate process, :success?, output
    output
  end

  # The command after the last "Next: ", which every installer refusal ends with.
  def refused(root, *)
    output = refusal(root, *)
    step = output[/.*Next: (.+?)\.?\s*\z/m, 1]
    refute_nil step, output
    refute_match(/\Aa person must decide/, step, output)
    step
  end

  def run_step(step)
    output, process = Open3.capture2e(environment, 'sh', '-c', step)
    assert_predicate process, :success?, output
  end
end
