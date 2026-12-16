# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'install_scenario_support'
require_relative 'release_preflight_helpers'
require_relative 'support/release_publish_fixture'
require_relative 'support/changed_tests'
require_relative 'support/git_template_fixture'

module GitTemplateFixtureTestSupport
  private

  def write_file_dir(base, name, body, mode: 0o644)
    path = File.join(base, name)
    FileUtils.mkdir_p(path)
    file = File.join(path, 'script')
    File.write(file, body)
    File.chmod(mode, file)
    path
  end

  def build_remote_pair(key)
    GitTemplateFixture.fetch(key) do |dir|
      remote = File.join(dir, 'remote.git')
      repo = File.join(dir, 'repo')
      run_git(dir, 'init', '--bare', '-q', remote)
      run_git(remote, 'symbolic-ref', 'HEAD', 'refs/heads/main')
      run_git(dir, 'init', '-q', '-b', 'main', repo)
      run_git(repo, 'remote', 'add', 'origin', remote)
      commit_and_push(repo, 'README.md', "base\n")
    end
  end

  def commit_and_push(repo, filename, body)
    File.write(File.join(repo, filename), body)
    run_git(repo, 'add', filename)
    run_git(repo, '-c', 'user.name=T', '-c', 'user.email=t@e', 'commit', '-qm', filename)
    run_git(repo, 'push', '-qu', 'origin', 'main')
  end

  def materialize_pair(template, base)
    repo = GitTemplateFixture.copy(File.join(template, 'repo'), File.join(base, 'repo'))
    remote = GitTemplateFixture.copy(File.join(template, 'remote.git'), File.join(base, 'remote.git'))
    GitTemplateFixture.rewrite_git_config(repo, { File.join(template, 'remote.git') => remote })
    [repo, remote]
  end

  def assert_rewritten_git_config(dir, template_remote, target)
    repo = File.join(dir, "repo-#{target.hash.abs}")
    run_git(dir, 'init', '-q', repo)
    run_git(repo, 'remote', 'add', 'origin', template_remote)
    run_git(repo, 'config', "url.#{template_remote}.insteadOf", 'https://example.com/shaka.git')
    GitTemplateFixture.rewrite_git_config(repo, { template_remote => target })
    assert_equal target, run_git(repo, 'config', 'remote.origin.url').strip
    assert_includes run_git(repo, 'config', '--get-regexp', '^url\.'), "url.#{target}.insteadof"
  end

  def assert_rewritten_push(dir, tpl_dir, dst_dir)
    tpl = File.join(dir, tpl_dir, 'remote.git')
    dst = File.join(dir, dst_dir, 'remote.git')
    repo = setup_special_pair(dir, tpl_dir, dst_dir, tpl, dst)
    base_sha = remote_main_sha(tpl)
    commit_and_push(repo, 'extra.txt', 'pushed')
    assert_equal [dst, base_sha], [run_git(repo, 'config', 'remote.origin.url').strip, remote_main_sha(tpl)]
    assert_includes run_git(repo, 'config', '--get-regexp', '^url\.'), "url.#{dst}.insteadof"
    assert_equal GitTemplateFixture.head_sha(repo), remote_main_sha(dst)
  end

  def setup_special_pair(dir, tpl_dir, dst_dir, template_remote, target_remote)
    source = File.join(dir, tpl_dir, 'repo')
    FileUtils.mkdir_p([File.dirname(template_remote), File.dirname(target_remote)])
    run_git(dir, 'init', '--bare', '-q', template_remote)
    run_git(dir, 'init', '-q', '-b', 'main', source)
    configure_special_source(source, template_remote)
    GitTemplateFixture.copy(template_remote, target_remote)
    repo = GitTemplateFixture.copy(source, File.join(dir, dst_dir, 'repo'))
    GitTemplateFixture.rewrite_git_config(repo, { template_remote => target_remote })
    repo
  end

  def configure_special_source(source, template_remote)
    run_git(source, 'remote', 'add', 'origin', template_remote)
    run_git(source, 'config', "url.#{template_remote}.insteadOf", 'https://example.invalid/repo.git')
    commit_and_push(source, 'README.md', "base\n")
  end

  def assert_isolated_remotes(first_pair, second_pair, template_remote, base_sha)
    first_repo, first_remote = first_pair
    second_repo, second_remote = second_pair
    assert_equal [base_sha, base_sha], [remote_main_sha(second_remote), remote_main_sha(template_remote)]
    assert_equal GitTemplateFixture.head_sha(first_repo), remote_main_sha(first_remote)
    assert_equal second_remote, run_git(second_repo, 'config', 'remote.origin.url').strip
  end

  def remote_main_sha(remote) = run_git(remote, 'rev-parse', 'refs/heads/main').strip

  def run_git(dir, *)
    output, status = Open3.capture2e('git', '-C', dir, *)
    assert_predicate status, :success?, output
    output
  end

  def worker_template_dir
    script = "require_relative 'test/support/git_template_fixture'; " \
             'puts GitTemplateFixture.fetch(:worker_isolation) { |d| File.write(File.join(d, "ok"), "1") }'
    output, status = Open3.capture2e(RbConfig.ruby, '-e', script, chdir: File.expand_path('..', __dir__))
    assert_predicate status, :success?, output
    output.strip
  end
end

class GitTemplateFixtureTest < Minitest::Test
  include GitTemplateFixtureTestSupport

  def test_fetch_builds_once_per_key
    builds = 0
    key = [:git_template_test_fetch, object_id]
    first = GitTemplateFixture.fetch(key) { |dir| (builds += 1) && File.write(File.join(dir, 'm'), 'ok') }
    assert_equal [first, 1], [GitTemplateFixture.fetch(key) { builds += 1 }, builds]
  end

  def test_fetch_discards_failed_builds
    key = [:git_template_test_failed, object_id]
    assert_raises(RuntimeError) { GitTemplateFixture.fetch(key) { raise 'boom' } }
    recovered = GitTemplateFixture.fetch(key) { |dir| File.write(File.join(dir, 'ok'), 'yes') }
    assert_equal 'yes', File.read(File.join(recovered, 'ok'))
  end

  def test_copies_isolate_both_sibling_and_template_remotes
    template = build_remote_pair([:git_template_test_isolation, object_id])
    template_remote = File.join(template, 'remote.git')
    base_sha = remote_main_sha(template_remote)
    Dir.mktmpdir('git-template-isolation') do |work|
      first_pair = materialize_pair(template, File.join(work, 'first'))
      second_pair = materialize_pair(template, File.join(work, 'second'))
      commit_and_push(first_pair.first, 'extra.txt', 'mutated')
      assert_isolated_remotes(first_pair, second_pair, template_remote, base_sha)
    end
  end

  def test_rewrite_git_config_handles_non_ascii_and_special_paths_for_git
    Dir.mktmpdir('git-template-rewrite') do |dir|
      template_remote = File.join(dir, 'café-tpl', 'remote.git')
      [File.join(dir, 'café', 'remote.git'), File.join(dir, 'path\\1$&+remote.git')].each do |target|
        assert_rewritten_git_config(dir, template_remote, target)
      end
    end
  end

  def test_posix_special_chars_in_template_and_target_push_to_target_remote
    skip 'Backslashes and tabs are not valid POSIX-style path tests on Windows' if WINDOWS

    Dir.mktmpdir('git-template-special') do |dir|
      [['qa\\tpl', 'qa\\dst'], ["qa\ttpl", "qa\tdst"]].each do |tpl_dir, dst_dir|
        assert_rewritten_push(dir, tpl_dir, dst_dir)
      end
    end
  end

  def test_rewrite_git_config_refuses_missing_paths
    Dir.mktmpdir('git-template-missing') do |dir|
      FileUtils.mkdir_p(File.join(dir, '.git'))
      File.write(File.join(dir, '.git/config'), "[remote \"origin\"]\n\turl = /tpl/remote.git\n")
      assert_raises(ArgumentError) { GitTemplateFixture.rewrite_git_config(dir, { '/absent/path' => '/x' }) }
    end
  end

  def test_initial_commit_keys_by_contents_and_reads_detached_head
    Dir.mktmpdir('git-template-initial') do |dir|
      first = write_file_dir(dir, 'first', "#!/bin/sh\necho one\n")
      second = write_file_dir(dir, 'second', "#!/bin/sh\necho two\n")

      [first, second].each { |path| GitTemplateFixture.initial_commit(path) }
      refute_equal GitTemplateFixture.head_sha(first), GitTemplateFixture.head_sha(second)
      assert_empty run_git(first, 'status', '--porcelain')
      run_git(first, 'checkout', '-q', '--detach', 'HEAD')
      assert_equal run_git(first, 'rev-parse', 'HEAD').strip, GitTemplateFixture.head_sha(first)
    end
  end

  def test_initial_commit_keys_by_executable_mode_on_posix
    skip 'Windows Git does not track POSIX executable mode bits' if WINDOWS

    Dir.mktmpdir('git-template-modes') do |dir|
      plain = write_file_dir(dir, 'plain', "#!/bin/sh\n", mode: 0o644)
      executable = write_file_dir(dir, 'exec', "#!/bin/sh\n", mode: 0o755)
      [plain, executable].each { |path| GitTemplateFixture.initial_commit(path) }
      refute_equal GitTemplateFixture.head_sha(plain), GitTemplateFixture.head_sha(executable)
    end
  end

  def test_copy_and_initial_commit_refuse_preexisting_targets
    Dir.mktmpdir('git-template-guards') do |dir|
      src = File.join(dir, 'src')
      dst = File.join(dir, 'dst')
      FileUtils.mkdir_p([src, dst, File.join(dst, '.git')])
      assert_raises(ArgumentError) { GitTemplateFixture.copy(src, dst) }
      assert_raises(ArgumentError) { GitTemplateFixture.initial_commit(dst) }
    end
  end

  def test_separate_worker_processes_use_distinct_cleaned_roots
    first, second = Array.new(2) { worker_template_dir }
    refute_equal first, second
    [first, second].each { |path| refute_path_exists path }
  end

  def test_changed_tests_reaches_shared_fixture_callers
    selector = ChangedTests.new(File.expand_path('..', __dir__))
    selected = selector.tests_for([%w[M test/support/git_template_fixture.rb]])
    %w[test/git_template_fixture_test.rb test/official_ruby_test.rb test/install_scenarios_test.rb
       test/release_preflight_test.rb test/release_publish_test.rb test/cli_opening_check_test.rb
       test/evidence_binding_test.rb test/private_delivery_test.rb].each do |file|
      assert_includes selected, file
    end
  end
end

class GitTemplateFixtureInstallCloneTest < Minitest::Test
  include InstallScenarioSupport

  def test_clone_to_observes_added_branch_tag_and_head_change
    git('-C', @root, 'checkout', '-qb', 'stable')
    commit(@root, 'stable branch')
    git('-C', @root, 'push', '-q', 'origin', 'stable')
    git('-C', @root, 'tag', 'v9.9.9')
    git('-C', @root, 'push', '-q', 'origin', 'refs/tags/v9.9.9')
    git('-C', @remote, 'symbolic-ref', 'HEAD', 'refs/heads/stable')

    cloned = clone_to(File.join(@directory, 'cloned'))
    assert_equal 'stable', git('-C', cloned, 'branch', '--show-current').strip
    assert_includes git('-C', cloned, 'tag', '-l').lines.map(&:strip), 'v9.9.9'
  end
end

class GitTemplateFixtureReleaseRemoteTest < Minitest::Test
  include ReleasePreflightHelpers

  def test_bare_remote_is_self_contained_and_points_origin_to_checkout
    refute_path_exists File.join(@remote, 'objects', 'info', 'alternates')
    assert_equal @root, GitTemplateFixture.run_git(@remote, 'config', 'remote.origin.url').strip
    FileUtils.rm_rf(@root)
    Dir.mktmpdir('release-fetch') do |dir|
      output, error, status = Open3.capture3('git', 'clone', '-q', @remote, File.join(dir, 'cloned'))
      assert_predicate status, :success?, "#{output}\n#{error}"
      assert_equal @head, GitTemplateFixture.head_sha(File.join(dir, 'cloned'))
    end
  end
end

class GitTemplateFixtureReleasePublishRemoteTest < Minitest::Test
  include ReleasePublishFixture

  def test_publish_bare_remote_points_origin_to_this_tests_checkout
    remote = File.join(@directory, 'origin.git')
    refute_path_exists File.join(remote, 'objects', 'info', 'alternates')
    assert_equal @root, GitTemplateFixture.run_git(remote, 'config', 'remote.origin.url').strip
  end
end
