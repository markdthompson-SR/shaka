# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'branch_head_fixture'
require_relative 'finish_command_test'
require 'json'
require 'shaka/finish/command'

# Real Git for `shaka finish --push`: a bare origin standing in for the PR's repository, the finish's clone on
# the PR branch, and a teammate who pushes to it. GitHub's answers come from a stub runner.
module FinishPushFixture
  include BranchHeadFixture
  include FinishCommandCapture

  def setup
    super
    git(@task, 'switch', '--quiet', '-c', 'pi/fix-login')
    @base = git(@task, 'rev-parse', 'main').strip
    @head = push_branch('author work')
    @plan = save_plan
  end

  private

  def finish_push(pull: {}, tip: nil, names: ->(url, repository) { url == @origin && repository == 'acme/app' })
    tip ||= git(@task, 'rev-parse', 'HEAD').strip
    arguments = ['acme/app', '7', '--push', tip, '--since', @plan, '--root', @task]
    output, status = capture { Shaka::Finish::Command.run(arguments, runner: runner(pull), names:) }
    [output.empty? ? {} : JSON.parse(output), status]
  end

  def assert_refused(remote: true, **)
    result, status = finish_push(**)

    assert_equal 1, status
    refute result['pushed']
    assert_equal @head, remote_head if remote
  end

  def runner(overrides)
    finish_runner(FinishTest::PULL.merge('headRefOid' => @head, 'baseRefOid' => @base).merge(overrides))
  end

  # The read the fix builds on, as the finish saves it before committing.
  def save_plan
    output, status = capture { Shaka::Finish::Command.run(['acme/app', '7', '--root', @task], runner: runner({})) }
    raise "finish plan failed: #{@stderr.string}" unless status.zero? && JSON.parse(output)['merge_base'] == @base

    File.join(@dir, 'plan.json').tap { |path| File.write(path, output) }
  end

  def push_branch(message)
    commit(@task, message)
    git(@task, 'push', '--quiet', 'origin', 'HEAD:refs/heads/pi/fix-login')
    git(@task, 'rev-parse', 'HEAD').strip
  end

  def fix_commit(message)
    commit(@task, message)
    git(@task, 'rev-parse', 'HEAD').strip
  end

  def teammate_push_to(branch, message)
    git(@dir, 'clone', '--quiet', '--branch', branch, @origin, @teammate)
    commit(@teammate, message)
    git(@teammate, 'push', '--quiet', 'origin', branch)
    git(@teammate, 'rev-parse', 'HEAD').strip
  end

  def remote_head = git(@task, 'ls-remote', @origin, 'refs/heads/pi/fix-login').split("\t").first
end

# Where `shaka finish --push` sends fix commits, and every case where it refuses.
class FinishPushTest < Minitest::Test
  include FinishPushFixture

  def test_pushes_one_ordinary_descendant_onto_the_prs_own_branch
    fix = fix_commit('Fix the redirect')

    result, status = finish_push

    assert_equal [0, true, fix], [status, result['pushed'], result['pushed_head']]
    assert_equal fix, remote_head
    assert_equal @head, git(@task, 'rev-parse', "#{fix}^").strip
    assert_equal({ 'push' => true, 'repository' => 'acme/app', 'branch' => 'pi/fix-login' }, result['fixes'])
  end

  def test_refuses_when_origin_names_another_repository
    fix_commit('Fix')

    assert_refused(names: Shaka::Finish.method(:names_repository?))
  end

  def test_refuses_a_fork_whatever_maintainers_may_edit
    fix_commit('Fix')

    assert_refused(pull: { 'isCrossRepository' => true, 'maintainerCanModify' => true })
  end

  def test_refuses_another_checked_out_branch
    git(@task, 'switch', '--quiet', '-c', 'shaka/other')
    fix_commit('Fix')

    assert_refused
  end

  # A fix may depend on the base it was made for, so a retarget means a new finish, not a push.
  def test_refuses_a_retarget_since_the_read
    fix_commit('Fix')

    assert_refused(pull: { 'baseRefName' => 'release' })
  end

  def test_refuses_when_the_pr_moved_since_the_read
    fix_commit('Fix')

    assert_refused(pull: { 'headRefOid' => 'e' * 40 })
  end

  # GitHub can lag a push; the branch on origin is what the lease protects.
  def test_refuses_a_teammate_push_github_has_not_reported_yet
    theirs = teammate_push_to('pi/fix-login', 'teammate')
    fix_commit('Fix')

    assert_refused(remote: false)
    assert_equal theirs, remote_head
  end

  def test_never_rewrites_the_authors_commits
    git(@task, 'commit', '--quiet', '--amend', '--allow-empty', '-m', 'author work, reworded')

    assert_refused
  end

  def test_refuses_a_fix_that_changes_shaka_settings
    FileUtils.mkdir_p(File.join(@task, '.agents/shaka'))
    File.write(File.join(@task, '.agents/shaka/config.yml'), "version: 1\n")
    git(@task, 'add', '.agents')
    fix_commit('Change settings')

    assert_refused
  end

  # The author may mark the PR a draft while the fix is prepared; a finish adds nothing to a draft.
  def test_refuses_a_draft
    fix_commit('Fix')

    assert_refused(pull: { 'isDraft' => true })
  end

  # The credential check read one tip; a commit added after it is never pushed.
  def test_refuses_a_branch_that_moved_past_the_inspected_tip
    inspected = fix_commit('Fix')
    fix_commit('Added after the credential check')

    result, status = finish_push(tip: inspected)

    assert_equal [1, @head], [status, remote_head]
    refute result['pushed']
  end

  # Origin's own rejection, as a protected branch gives, proves nothing landed, so the fix is described instead.
  def test_a_branch_origin_rejects_is_refused
    hook = File.join(@origin, 'hooks', 'pre-receive')
    File.write(hook, "#!/bin/sh\necho protected >&2\nexit 1\n")
    File.chmod(0o755, hook)
    fix_commit('Fix')

    assert_refused
  end

  def test_refuses_without_a_fix_commit
    assert_refused
  end
end

# A branch that moves during the push, or a push whose outcome is uncertain, never misreports the remote.
class FinishPushRecoveryTest < Minitest::Test
  include FinishPushFixture

  # The settings guard inspected one commit; a branch that moves after it pushes nothing.
  def test_pushes_only_the_tip_the_settings_guard_inspected
    fix_commit('Fix')

    after_guard(-> { fix_commit('Added after the check') }) { assert_refused }
  end

  # Another process in this checkout pushes and accepts a later commit mid-push; the lease stays on the plan head.
  def test_pushes_only_on_the_plan_head
    middle = fix_commit('Middle')
    fix_commit('Fix')
    advance = lambda do
      git(@task, 'push', '--quiet', 'origin', "#{middle}:refs/heads/pi/fix-login")
      branch_head.accept(middle)
    end

    after_guard(advance) { assert_refused(remote: false) }
    assert_equal middle, remote_head
  end

  # A push whose acknowledgement is lost may still have landed; origin holding the fix pauses with its head.
  def test_a_push_that_errors_after_landing_pauses_with_its_head
    fix = fix_commit('Fix')

    result, status = replacing_push(lost_reply) { finish_push }

    assert_equal [2, true, fix, 'unconfirmed'], [status, result['pushed'], result['pushed_head'], result['state']]
    assert_equal fix, remote_head
  end

  # A failure to start Git after the push landed still pauses with the pushed head.
  def test_a_process_error_after_landing_pauses_with_its_head
    fix = fix_commit('Fix')
    lost = ->(push, *arguments) { push.call(*arguments) && raise(Errno::EAGAIN) }

    result, status = replacing_push(lost) { finish_push }

    assert_equal [2, 'unconfirmed', fix, fix], [status, result['state'], result['pushed_head'], remote_head]
  end

  # When origin is neither at the plan head nor at the fix, nobody can tell whether the fix landed.
  def test_a_push_that_errors_with_origin_elsewhere_pauses_with_the_attempt
    fix = fix_commit('Fix')
    elsewhere = -> { git(@task, 'push', '--quiet', 'origin', "#{@base}:refs/heads/pi/fix-login", '--force') }

    result, status = replacing_push(lost_reply(elsewhere)) { finish_push }

    assert_equal [2, nil, 'unknown', fix], [status, result['pushed'], result['state'], result['attempted']]
  end

  def test_a_push_whose_outcome_cannot_be_read_pauses_with_the_attempt
    skip 'An unreadable file needs POSIX permissions' if Gem.win_platform? || Process.uid.zero?
    fix = fix_commit('Fix')
    config = File.join(@task, '.git', 'config')

    result, status = replacing_push(lost_reply(-> { File.chmod(0o000, config) })) { finish_push }
    File.chmod(0o644, config)

    assert_equal [2, 'unknown', fix, fix], [status, result['state'], result['attempted'], remote_head]
  end

  # A refused or failed push can still have landed, so even origin at the plan head pauses instead of refusing.
  def test_a_push_that_errors_with_origin_at_the_plan_head_pauses
    fix = fix_commit('Fix')

    result, status = replacing_push(->(*) { raise Shaka::Error, 'git push was refused' }) { finish_push }

    assert_equal [2, 'unknown', fix, @head], [status, result['state'], result['attempted'], remote_head]
    assert_includes result['guidance'], 'may have landed'
  end

  # A push that landed but could not be recorded keeps its pushed head and pauses instead of reading as unpushed.
  def test_a_landed_push_that_cannot_be_recorded_pauses_with_its_head
    branch_head.accept(@head)
    fix = fix_commit('Fix')
    accept = Shaka::BranchHead.instance_method(:accept)
    Shaka::BranchHead.define_method(:accept) { |*| raise Shaka::Error, 'config is locked' }

    result, status = finish_push

    assert_equal [2, true, 'unconfirmed', fix], [status, result['pushed'], result['state'], result['pushed_head']]
    assert_equal fix, remote_head
  ensure
    Shaka::BranchHead.define_method(:accept, accept)
  end

  private

  # A push that lands, then runs `after`, then loses Git's acknowledgement.
  def lost_reply(after = -> {})
    lambda do |push, *arguments|
      push.call(*arguments)
      after.call
      raise Shaka::Error, 'git push timed out, so it may have landed'
    end
  end

  # Runs `after` once the settings guard passes, then restores the guard.
  def after_guard(after)
    guard = Shaka::Configuration::FeatureGuard.method(:check)
    Shaka::Configuration::FeatureGuard.define_singleton_method(:check) { |**options| guard.call(**options).tap { after.call } }
    yield
  ensure
    Shaka::Configuration::FeatureGuard.define_singleton_method(:check, guard)
  end

  # Replaces the Git push with `replacement`, which receives the real push first.
  def replacing_push(replacement)
    push = Shaka::BranchHead::Destination.instance_method(:push)
    Shaka::BranchHead::Destination.define_method(:push) { |*arguments| replacement.call(push.bind(self), *arguments) }
    yield
  ensure
    Shaka::BranchHead::Destination.define_method(:push, push)
  end
end
