# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'shaka/hosts/claude_stop_hook'

# Builds a hook whose git, gh, and handoff answers come from a table.
module ClaudeStopHookFixtures
  PUSHED = 'a' * 40
  BASE = 'b' * 40
  URL = 'https://github.com/acme/widgets/pull/7'
  RUNTIME = ->(_cwd) { ['/repo', { 'PATH' => '/safe' }, 'git', 'gh'] }

  # Answers each command the hook runs by name; a nil answer is a failed command.
  class FakeRunner
    attr_reader :calls, :answers

    def initialize(answers)
      @answers = answers
      @calls = []
    end

    def call(_env, *command, chdir:)
      @calls << [command, chdir]
      answer = @answers[name(command)]
      answer.respond_to?(:call) ? answer.call : answer
    end

    private

    def name(command)
      return 'handoff' if command.include?(Shaka::ClaudeStopHook::HELPER)
      return command.take(3).join(' ') if command.first == 'gh'
      return "git show-ref #{command[6]}" if command[3] == 'show-ref'
      return "git #{command[3]}" unless command[3] == 'rev-parse'

      command[4] == '--verify' ? "git verify #{command[6]}" : 'git HEAD'
    end
  end

  def pull(state: 'OPEN', owner: 'acme', branch: 'task')
    JSON.generate([{ 'number' => 7, 'url' => URL, 'state' => state, 'headRefName' => branch,
                     'headRepository' => { 'name' => 'widgets' }, 'headRepositoryOwner' => { 'login' => owner } }])
  end

  def runner(owed: ['Publish the description for the current head.'], local: PUSHED, marker: PUSHED, pull: self.pull)
    default = { 'data' => { 'repository' => { 'defaultBranchRef' => { 'name' => 'main',
                                                                      'target' => { 'oid' => BASE } } } } }
    FakeRunner.new('git show-ref refs/heads/task' => local, "git verify #{local}^{commit}" => local,
                   'git symbolic-ref' => "refs/heads/task\n", 'git config' => marker,
                   "git verify #{BASE}^{commit}" => BASE, 'gh pr list' => pull,
                   'gh api graphql' => JSON.generate(default),
                   'handoff' => JSON.generate('state' => 'OPEN', 'owed' => owed))
  end

  PUSH_URL = ->(*) { 'git@github.com:acme/widgets.git' }

  def hook(runner, push_url: PUSH_URL) = Shaka::ClaudeStopHook.new(runner:, runtime: RUNTIME, push_url:)

  def stop(runner, payload = { 'stop_hook_active' => false, 'cwd' => '/work' })
    hook(runner).call(JSON.generate(payload))
  end

  def handoff_command(fake) = fake.calls.find { |call, _| call.include?(Shaka::ClaudeStopHook::HELPER) }&.first

  # The first git command with this subcommand, or the first gh command starting with these words.
  def command_named(fake, *words)
    fake.calls.map(&:first).find { |call| call[3] == words.first || call.take(words.size) == words }
  end
end

# The Stop hook must remind an agent that owes PR work, and let every other turn end.
class ClaudeStopHookTest < Minitest::Test
  include ClaudeStopHookFixtures

  # Break: ignoring handoff's owed list lets the agent end the turn with the description stale.
  def test_owed_work_blocks_the_turn_with_the_list
    status, message = stop(runner)
    assert_equal Shaka::ClaudeStopHook::BLOCK, status
    assert_includes message, URL
    assert_includes message, '- Publish the description for the current head.'
  end

  # Break: without the once-per-turn rule an item the agent cannot settle traps it until the host's cap.
  def test_a_turn_already_continued_by_a_stop_hook_ends_without_any_lookup
    fake = runner
    assert_equal [0, nil], stop(fake, 'stop_hook_active' => true, 'cwd' => '/work')
    assert_empty fake.calls
  end

  # Break: a lookup on every branch would spend GitHub calls in every Claude Code session.
  def test_a_branch_shaka_never_pushed_makes_no_github_call
    fake = runner(marker: nil)
    assert_equal [0, nil], stop(fake)
    assert(fake.calls.none? { |command, _| command.first == 'gh' })
  end

  # Break: a failed lookup counted as nothing owed lets the unpushed check alone block while GitHub is down.
  def test_failed_lookups_fail_open_even_with_unpushed_commits
    unpushed = 'c' * 40
    ['handoff', 'gh api graphql', 'git show-ref refs/heads/task', "git verify #{unpushed}^{commit}"].each do |failing|
      fake = runner(local: unpushed)
      fake.answers.delete(failing)
      assert_equal [0, nil], stop(fake), failing
    end
  end

  # Break: a PR merged while the hook ran would still be reported as owing a push.
  def test_nothing_owed_or_a_pull_closed_during_the_hook_lets_the_turn_end
    assert_equal [0, nil], stop(runner(owed: []))
    fake = runner(local: 'c' * 40)
    fake.answers['handoff'] = JSON.generate('state' => 'MERGED', 'owed' => [])
    assert_equal [0, nil], stop(fake)
  end

  # Break: unpushed commits leave the PR description describing an older head.
  def test_unpushed_local_commits_are_owed
    status, message = stop(runner(owed: [], local: 'c' * 40))
    assert_equal Shaka::ClaudeStopHook::BLOCK, status
    assert_includes message, 'Local commit ccccccc is not the head this checkout pushed'
  end

  def test_unreadable_input_lets_the_turn_end
    assert_equal [0, nil], hook(runner).call('{')
    assert_equal [0, nil], hook(runner).call('[]')
  end
end

# The hook must ask about the checkout's own PR, under the default branch's current policy.
class ClaudeStopHookLookupTest < Minitest::Test
  include ClaudeStopHookFixtures

  # Break: dropping --head or --ref makes handoff refuse or miss a teammate's push.
  def test_handoff_runs_for_the_pushed_head_against_the_default_branch_commit
    fake = runner
    stop(fake)
    assert_equal(['handoff', 'acme/widgets', '7', '--head', PUSHED, '--root', '/repo', '--ref', BASE],
                 handoff_command(fake).drop_while { it != 'handoff' })
    assert(fake.calls.all? { |_, chdir| chdir == '/repo' })
  end

  # Break: a live default-branch commit this checkout never fetched makes handoff fail, silently allowing the stop.
  # An older default-branch commit could apply superseded policy, so handoff waits for the live one.
  def test_an_unfetched_default_commit_is_fetched_before_handoff
    fetched = false
    fake = runner
    fake.answers.merge!("git verify #{BASE}^{commit}" => -> { BASE if fetched },
                        'git fetch' => -> { (fetched = true) && '' })
    assert_equal Shaka::ClaudeStopHook::BLOCK, stop(fake).first
    assert_equal BASE, handoff_command(fake).last
    assert_equal ['git@github.com:acme/widgets.git', BASE], command_named(fake, 'fetch').last(2)
  end

  def test_an_unavailable_default_commit_lets_the_turn_end
    fake = runner
    fake.answers.delete("git verify #{BASE}^{commit}")
    assert_equal [0, nil], stop(fake)
    assert_nil handoff_command(fake)
  end

  # Break: trusting GH_REPO or gh's default repository can remind the agent about another repository's PR, and
  # gh pr view reads a numeric branch name as a PR number.
  def test_only_an_open_pull_from_origins_own_branch_counts
    fake = runner
    stop(fake)
    assert_equal %w[--repo acme/widgets --head task --state open --limit 1000],
                 command_named(fake, 'gh', 'pr', 'list')[3, 8]
    [pull(owner: 'someone-else'), pull(branch: 'other'), pull(state: 'MERGED'), '[]', nil].each do |answer|
      assert_equal [0, nil], stop(runner(pull: answer)), answer.inspect
    end
  end

  # Break: rejecting a list with a same-named fork PR beside this branch's own PR skips the reminder.
  def test_this_branchs_pull_is_found_beside_a_fork_pull_of_the_same_name
    both = JSON.parse(pull(owner: 'someone-else')) + JSON.parse(pull)
    assert_equal Shaka::ClaudeStopHook::BLOCK, stop(runner(pull: JSON.generate(both))).first
  end

  # Break: a push URL the branch-head guard refuses, such as one a rewrite redirects, must not be looked up.
  def test_a_refused_push_url_lets_the_turn_end
    fake = runner
    refused = ->(*) { raise Shaka::Error, 'insteadOf rewrites the origin push URL again' }
    assert_equal [0, nil], hook(fake, push_url: refused).call(JSON.generate('cwd' => '/work'))
    assert(fake.calls.none? { |command, _| command.first == 'gh' })
  end

  # Break: --short spells a branch shadowed by a same-named tag as heads/task, so its marker is never found.
  def test_the_marker_is_read_for_the_full_branch_name
    fake = runner
    stop(fake)
    assert_equal 'branch.task.shakaAcceptedHead', command_named(fake, 'config').last
  end
end

# The hook runs at every turn end, often in a checkout under review, so it must not run that checkout's tools.
class ClaudeStopHookProcessTest < Minitest::Test
  # Break: reading command output in a US-ASCII locale makes strip raise on handoff's UTF-8 status line.
  def test_the_runner_reads_command_output_as_utf8
    external = Encoding.default_external
    Encoding.default_external = Encoding::US_ASCII
    output = Shaka::ClaudeStopHookProcess::RUNNER.call({}, RbConfig.ruby, '-e', 'print "PR · open"', chdir: Dir.pwd)
    assert_equal 'PR · open', output.strip
  ensure
    Encoding.default_external = external
  end

  # Break: an inherited GH_HOST sends every read to another GitHub host, and GH_REPO to another repository.
  def test_gh_reads_only_github_com
    skip 'gh is not installed' unless system('gh', '--version', out: File::NULL, err: File::NULL)
    Dir.mktmpdir do |dir|
      system('git', 'init', '-q', dir, exception: true)
      env = Shaka::ClaudeStopHookProcess::RUNTIME.call(dir)[1]
      assert_equal 'github.com', env['GH_HOST']
      assert env.key?('GH_REPO') && env['GH_REPO'].nil?
    end
  end

  # Break: running git from the inherited PATH executes a git committed in the checkout at every turn end.
  def test_the_subcommand_never_runs_a_git_committed_in_the_checkout
    Dir.mktmpdir do |dir|
      system('git', 'init', '-q', dir, exception: true)
      sentinel = File.join(dir, 'ran')
      bin = planted_git(dir, sentinel)
      status = helper_stop(dir, 'PATH' => [bin, ENV.fetch('PATH')].join(File::PATH_SEPARATOR))
      assert_equal 0, status.exitstatus
      refute_path_exists sentinel
    end
  end

  private

  def planted_git(dir, sentinel)
    bin = File.join(dir, 'bin')
    FileUtils.mkdir_p(bin)
    File.write(File.join(bin, 'git'), "#!/bin/sh\ntouch '#{sentinel}'\nexit 1\n")
    File.chmod(0o755, File.join(bin, 'git'))
    bin
  end

  # The subcommand reads stdin and writes any reminder to stderr, which Claude Code returns to the agent.
  def helper_stop(dir, env)
    payload = JSON.generate('stop_hook_active' => false, 'cwd' => dir)
    helper = File.expand_path('../skills/shaka/scripts/shaka.rb', __dir__)
    Open3.capture3(env, RbConfig.ruby, helper, 'claude-stop-hook', stdin_data: payload).last
  end
end

# Real-Git fixture repo for testing mid-hook branch switches against actual git ref lookups.
module ClaudeStopHookRealGitFixtures
  GIT_ENV = Shaka::WorkflowVersion::GIT_ENVIRONMENT.merge(
    'GIT_CONFIG_GLOBAL' => File::NULL, 'GIT_CONFIG_NOSYSTEM' => '1',
    'GIT_ATTR_NOSYSTEM' => '1', 'GIT_CEILING_DIRECTORIES' => nil
  ).freeze

  private

  def with_two_branch_repo
    Dir.mktmpdir do |dir|
      fixture_git(dir, 'init', '-q', '--initial-branch=main', '--object-format=sha1', '--template=')
      base_sha = empty_commit(dir, 'base')
      fixture_git(dir, 'checkout', '-q', '-b', 'other')
      empty_commit(dir, 'other branch work')
      fixture_git(dir, 'checkout', '-q', '-b', 'task', base_sha)
      task_sha = empty_commit(dir, 'task work')
      fixture_git(dir, 'config', '--local', 'branch.task.shakaAcceptedHead', task_sha)
      yield dir, base_sha
    end
  end

  def fixture_git(dir, *arguments)
    output, error, status = Open3.capture3(GIT_ENV, 'git', '-C', dir, *arguments)
    raise "git #{arguments.join(' ')} failed: #{error}" unless status.success?

    output.strip
  end

  def empty_commit(dir, message)
    fixture_git(dir, '-c', 'user.name=Test', '-c', 'user.email=test@example.com',
                'commit', '-q', '--allow-empty', '-m', message)
    fixture_git(dir, 'rev-parse', 'HEAD')
  end

  def run_with_real_git(dir, base_sha)
    ran = false
    runner = real_git_runner(base_sha) do
      ran = true
      yield
    end
    hook = Shaka::ClaudeStopHook.new(runner:, runtime: real_git_runtime, push_url: ClaudeStopHookFixtures::PUSH_URL)
    result = hook.call(JSON.generate('stop_hook_active' => false, 'cwd' => dir))
    assert ran, 'expected hook to reach handoff'
    result
  end

  def real_git_runtime
    lambda do |cwd|
      root = Shaka::BranchHead::Destination.worktree_root(File.realpath(cwd))
      env, git = Shaka::BranchHead::Destination.runtime(root)
      [root, env.merge(GIT_ENV), git, 'gh']
    end
  end

  def real_git_runner(base_sha)
    default = JSON.generate('data' => { 'repository' => { 'defaultBranchRef' => {
                              'name' => 'main', 'target' => { 'oid' => base_sha }
                            } } })
    lambda do |env, *command, chdir:|
      if command.include?(Shaka::ClaudeStopHook::HELPER) then yield
      elsif command.first == 'gh' then command[1] == 'pr' ? pull : default
      else Shaka::ClaudeStopHookProcess::RUNNER.call(env, *command, chdir:)
      end
    end
  end
end

# Switching branches mid-hook must never attach another branch's commit or emit a stale reminder.
class ClaudeStopHookBranchSwitchTest < Minitest::Test
  include ClaudeStopHookFixtures
  include ClaudeStopHookRealGitFixtures

  # Break: switching branches or detaching HEAD during network calls emits a stale reminder for the original PR.
  def test_switching_or_detaching_branch_mid_hook_lets_the_turn_end
    ["refs/heads/other\n", nil].each do |after_switch|
      branch = "refs/heads/task\n"
      fake = runner(owed: ['Publish the description for the current head.'])
      fake.answers['git symbolic-ref'] = -> { branch }
      fake.answers['handoff'] = lambda do
        branch = after_switch
        JSON.generate('state' => 'OPEN', 'owed' => ['Publish the description for the current head.'])
      end
      assert_equal [0, nil], stop(fake), after_switch.inspect
    end
  end

  # Break: reading bare HEAD instead of refs/heads/<branch> compares another branch's commit against this PR.
  def test_unpushed_reads_the_captured_branch_ref
    fake = runner(owed: [], local: 'c' * 40)
    assert_equal Shaka::ClaudeStopHook::BLOCK, stop(fake).first
    assert_equal %w[--verify --hash refs/heads/task], command_named(fake, 'show-ref').last(3)
    assert(fake.calls.map(&:first).none? { it[3] == 'rev-parse' && it.last == 'HEAD' })
  end

  def test_non_sha_branch_ref_output_lets_the_turn_end
    assert_equal [0, nil], stop(runner(local: 'not-a-sha'))
  end

  # Break: a symbolic ref outside refs/heads/ must not be treated as a local branch name.
  def test_a_non_branch_symbolic_ref_lets_the_turn_end_without_github_calls
    ['refs/remotes/origin/main', 'refs/heads/'].each do |ref|
      fake = runner
      fake.answers['git symbolic-ref'] = "#{ref}\n"
      assert_equal [0, nil], stop(fake), ref
      assert(fake.calls.none? { |command, _| command.first == 'gh' })
    end
  end

  # Break: reading bare HEAD after a mid-hook checkout tells the agent to push the other branch's commit,
  # and detaching HEAD mid-hook emits stale owed items for the original branch.
  def test_real_git_branch_switch_or_detach_mid_hook_lets_the_turn_end
    [[%w[checkout -q other], []], [%w[checkout -q --detach], ['Publish the description.']]].each do |checkout, owed|
      with_two_branch_repo do |dir, base_sha|
        result = run_with_real_git(dir, base_sha) do
          fixture_git(dir, *checkout)
          JSON.generate('state' => 'OPEN', 'owed' => owed)
        end
        assert_equal [0, nil], result, checkout.join(' ')
      end
    end
  end

  # Break: rev-parse can fall back to refs/tags/refs/heads/<branch> if the branch ref disappears while HEAD names it.
  def test_real_git_missing_branch_shadowed_by_tag_lets_the_turn_end
    with_two_branch_repo do |dir, base_sha|
      other_sha = fixture_git(dir, 'rev-parse', 'refs/heads/other')
      fixture_git(dir, 'update-ref', 'refs/tags/refs/heads/task', other_sha)
      result = run_with_real_git(dir, base_sha) do
        fixture_git(dir, 'update-ref', '-d', 'refs/heads/task')
        JSON.generate('state' => 'OPEN', 'owed' => [])
      end
      assert_equal [0, nil], result
    end
  end

  # Break: reading refs/heads/<branch> must still detect genuine unpushed commits on the task branch.
  def test_real_git_unpushed_commit_on_task_branch_still_blocks
    with_two_branch_repo do |dir, base_sha|
      head_sha = empty_commit(dir, 'unpushed')
      status, message = run_with_real_git(dir, base_sha) { JSON.generate('state' => 'OPEN', 'owed' => []) }
      assert_equal Shaka::ClaudeStopHook::BLOCK, status
      assert_includes message, "Local commit #{head_sha[0, 7]} is not the head this checkout pushed"
    end
  end
end
