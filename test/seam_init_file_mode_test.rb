# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/script_command'
require 'fileutils'
require 'json'
require 'shellwords'
require 'shaka/executable_file'

# Team setup where Git ignores file modes. Git on Windows creates every repository that way, so these
# tests keep its own setting there and turn core.fileMode off elsewhere.
module SeamInitFileModeHelpers
  WRAPPERS = %w[.agents/shaka/bin/setup .agents/shaka/bin/test .agents/shaka/bin/validate].freeze
  GENERATED = ['.agents/shaka.md', '.agents/shaka/config.yml', *WRAPPERS].freeze

  def with_repository
    Dir.mktmpdir('shaka-seam-mode') do |root|
      FileUtils.mkdir_p(File.join(root, 'bin'))
      File.write(File.join(root, 'bin/check'), "#!/bin/sh\necho checked\n")
      File.chmod(0o755, File.join(root, 'bin/check'))
      git(root, 'init', '-q', '--initial-branch', 'main')
      git(root, 'config', 'core.fileMode', 'false') unless Shaka::ExecutableFile.windows?
      yield File.realpath(root)
    end
  end

  def commands
    ['--setup-command', 'bin/check', '--validate-command', 'bin/check', '--test-command', 'bin/check',
     '--review-policy', 'none']
  end

  def init!(root)
    _output, error, status = shaka('seam', 'init', '--root', root, *commands)
    assert_predicate status, :success?, error
    error
  end

  def shaka(*arguments)
    environment = arguments.first.is_a?(Hash) ? arguments.shift : {}
    Open3.capture3(GIT_ENV_CLEARED.merge(environment), *SHAKA_COMMAND, *arguments)
  end

  def assert_unchanged_index(root)
    before = git(root, 'ls-files', '--stage')
    yield
    assert_equal before, git(root, 'ls-files', '--stage')
  end

  def assert_unix_line_endings(root, path)
    refute_includes File.binread(File.join(root, path)), "\r", path
    refute_includes git(root, 'cat-file', '-p', "HEAD:#{path}"), "\r", path
  end

  def ignore(root, pattern) = File.write(File.join(root, '.gitignore'), "#{pattern}\n")

  def suggested_command(error) = Shellwords.split(error[/`git ([^`]+)`/, 1])

  # Stages a script the repository owner wrote, then puts the generated one back in the working tree.
  def stage_custom_setup(root)
    path = File.join(root, WRAPPERS.first)
    generated = File.binread(path)
    File.binwrite(path, "#!/bin/sh\necho mine\n")
    git(root, 'add', '--chmod=-x', '--', WRAPPERS.first)
    File.binwrite(path, generated)
  end

  def commit_all(root)
    git(root, 'add', '-A')
    git(root, '-c', 'user.name=Test', '-c', 'user.email=test@example.com', 'commit', '-qm', 'setup')
  end

  def index_modes(root)
    git(root, 'ls-files', '--stage', '--', '.agents').lines(chomp: true).to_h do |line|
      entry, path = line.split("\t", 2)
      [path, entry.split.first]
    end
  end

  def git(root, *)
    output, error, status = Open3.capture3(GIT_ENV_CLEARED, 'git', '-C', root, *, binmode: true)
    raise error unless status.success?

    output
  end

  def commit_without_execute_bit(root)
    git(root, 'add', '--chmod=-x', '--', *WRAPPERS)
    commit_all(root)
  end

  def check_commit(root) = shaka('seam', 'check', '--root', root, '--ref', 'HEAD')

  def with_env(overrides)
    saved = overrides.keys.to_h { |key| [key, ENV.fetch(key, nil)] }
    overrides.each { |key, value| ENV[key] = value }
    yield
  ensure
    saved&.each { |key, value| ENV[key] = value }
  end
end

class SeamInitFileModeTest < Minitest::Test
  include SeamInitFileModeHelpers

  def test_settings_committed_after_init_are_accepted_from_the_commit
    with_repository do |root|
      init!(root)
      commit_all(root)

      output, error, status = check_commit(root)

      assert_predicate status, :success?, error
      assert_equal 'trusted/ref', JSON.parse(output).dig('validation', 'mode')
    end
  end

  def test_init_says_which_files_it_staged_and_stages_no_others
    with_repository do |root|
      error = init!(root)

      assert_equal WRAPPERS.to_h { [it, '100755'] }, index_modes(root)
      WRAPPERS.each { |path| assert_includes error, path }
      assert_includes error, 'staged'
    end
  end

  def test_repeat_init_accepts_its_own_files_after_a_commit
    with_repository do |root|
      init!(root)
      commit_all(root)

      assert_unchanged_index(root) { assert_empty init!(root) }
      assert_empty git(root, 'status', '--porcelain', '--', '.agents')
    end
  end

  def test_repeat_init_leaves_a_different_staged_script_alone
    with_repository do |root|
      init!(root)
      stage_custom_setup(root)

      assert_unchanged_index(root) { init!(root) }
      File.delete(File.join(root, WRAPPERS.first))
      assert_unchanged_index(root) { init!(root) }
    end
  end

  def test_repeat_init_leaves_a_staged_deletion_alone
    with_repository do |root|
      init!(root)
      commit_all(root)
      git(root, 'rm', '-q', '--cached', '--', WRAPPERS.first)

      assert_unchanged_index(root) { init!(root) }
      assert_path_exists File.join(root, WRAPPERS.first)
    end
  end

  def test_repeat_init_leaves_scripts_removed_with_git_rm_unstaged
    [WRAPPERS.first(1), WRAPPERS].each do |removed|
      with_repository do |root|
        init!(root)
        commit_all(root)
        git(root, 'rm', '-q', '--', *removed)

        assert_unchanged_index(root) { assert_empty init!(root) }
        removed.each { |path| assert_path_exists File.join(root, path) }
      end
    end
  end

  def test_repeat_init_leaves_committed_scripts_missing_from_disk_unstaged
    with_repository do |root|
      init!(root)
      commit_without_execute_bit(root)
      WRAPPERS.each { |path| File.delete(File.join(root, path)) }

      assert_unchanged_index(root) { assert_empty init!(root) }
    end
  end

  def test_init_ignores_an_index_inherited_from_another_repository
    with_repository do |root|
      other = File.join(root, 'other-index')
      _output, error, status = shaka({ 'GIT_INDEX_FILE' => other }, 'seam', 'init', '--root', root, *commands)

      assert_predicate status, :success?, error
      refute_path_exists other
      assert_equal WRAPPERS, index_modes(root).keys
    end
  end

  def test_the_refusal_names_a_command_that_fixes_every_script
    with_repository do |root|
      init!(root)
      commit_without_execute_bit(root)
      _output, error, = check_commit(root)

      git(root, *suggested_command(error))
      commit_all(root)

      _output, error, status = check_commit(root)
      assert_predicate status, :success?, error
    end
  end
end

class SeamInitFileModeBoundaryTest < Minitest::Test
  include SeamInitFileModeHelpers

  # A carriage return in the first line would stop a script. Git for Windows turns core.autocrlf on.
  def test_generated_files_keep_unix_line_endings_on_disk_and_in_the_commit
    %w[false true].each do |autocrlf|
      with_repository do |root|
        git(root, 'config', 'core.autocrlf', autocrlf)
        init!(root)
        commit_all(root)

        GENERATED.each { |path| assert_unix_line_endings(root, path) }
        assert_predicate check_commit(root).last, :success?
      end
    end
  end

  def test_a_generated_script_runs
    with_repository do |root|
      init!(root)

      output, status = Open3.capture2e(GIT_ENV_CLEARED, *script_command(File.join(root, WRAPPERS.first)))

      assert_predicate status, :success?, output
      assert_includes output, 'checked'
    end
  end

  def test_init_reports_what_to_fix_when_git_refuses_to_stage
    with_repository do |root|
      ignore(root, '.agents/')

      error = init!(root)

      assert_empty index_modes(root)
      assert_includes error, 'ignored by one of your .gitignore files'
      File.delete(File.join(root, '.gitignore'))
      git(root, *suggested_command(error))
      assert_equal WRAPPERS.to_h { [it, '100755'] }, index_modes(root)
    end
  end

  def test_init_names_the_scripts_it_staged_when_git_refuses_only_some
    with_repository do |root|
      ignore(root, WRAPPERS[1])
      accepted = WRAPPERS - [WRAPPERS[1]]

      staged, refused = init!(root).split('could not stage', 2)

      assert_equal accepted, index_modes(root).keys
      assert_equal(accepted, WRAPPERS.select { staged.include?(it) })
      assert_equal ['--literal-pathspecs', 'add', '--chmod=+x', '--', WRAPPERS[1]], suggested_command(refused)
    end
  end

  def test_init_reads_the_repository_setting_despite_an_inherited_config_file
    with_repository do |root|
      elsewhere = File.join(root, 'elsewhere.cfg')
      File.write(elsewhere, '')
      _output, error, status = shaka({ 'GIT_CONFIG' => elsewhere }, 'seam', 'init', '--root', root, *commands)

      assert_predicate status, :success?, error
      assert_equal WRAPPERS, index_modes(root).keys
    end
  end

  def test_init_ignores_inherited_git_config_parameters
    with_repository do |root|
      env = { 'GIT_CONFIG_PARAMETERS' => "'core.fileMode'='true'" }
      _output, error, status = shaka(env, 'seam', 'init', '--root', root, *commands)

      assert_predicate status, :success?, error
      assert_equal WRAPPERS.to_h { [it, '100755'] }, index_modes(root)
    end
  end

  def test_init_ignores_inherited_git_config_count
    with_repository do |root|
      env = { 'GIT_CONFIG_COUNT' => '1', 'GIT_CONFIG_KEY_0' => 'core.fileMode', 'GIT_CONFIG_VALUE_0' => 'true' }
      _output, error, status = shaka(env, 'seam', 'init', '--root', root, *commands)

      assert_predicate status, :success?, error
      assert_equal WRAPPERS.to_h { [it, '100755'] }, index_modes(root)
    end
  end

  def test_fixture_git_helper_ignores_an_inherited_index_file
    Dir.mktmpdir('shaka-caller-index') do |outside|
      caller_index = File.join(outside, 'index')
      with_env('GIT_INDEX_FILE' => caller_index) do
        with_repository do |root|
          init!(root) && commit_all(root)
          assert_predicate check_commit(root).last, :success?
        end
      end
      refute_path_exists caller_index
    end
  end

  def test_init_leaves_the_index_alone_when_git_records_modes
    skip 'Git on Windows ignores file modes' if Shaka::ExecutableFile.windows?

    with_repository do |root|
      git(root, 'config', 'core.fileMode', 'true')

      assert_empty init!(root)
      assert_empty index_modes(root)
    end
  end

  def test_private_setup_stages_nothing
    with_repository do |root|
      commit_all(root)
      sha = git(root, 'rev-parse', 'HEAD').strip

      assert_unchanged_index(root) do
        _output, error, status = shaka('seam', 'private', 'setup', '--root', root, '--ref', sha, *commands,
                                       '--no-personal-file')
        assert_predicate status, :success?, error unless Shaka::ExecutableFile.windows?
      end
    end
  end
end
