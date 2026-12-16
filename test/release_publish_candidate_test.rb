# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/release_publish_fixture'

# A candidate release publishes the commit its vVERSION.rc.N tag names, after main has moved on.
class ReleasePublishCandidateTest < Minitest::Test
  include ReleasePublishFixture

  def setup
    super
    @approval = candidate_approval
  end

  def test_publishes_the_tagged_candidate_after_main_moved
    push_annotated_tag(name: 'v1.2.0.rc.1')
    advance_main
    assert_equal %i[push_tag push_gem create_release], publish
    assert_equal @commit, remote_tag
    assert_equal "Fixes things.\n", release_record.fetch('body')
  end

  # A merge another checkout pushed during preparation is not in this checkout yet. A dry run
  # refuses rather than fetch it; publication fetches it.
  def test_publishes_after_a_merge_this_checkout_has_not_fetched
    push_annotated_tag(name: 'v1.2.0.rc.1')
    merge_from_another_checkout
    objects = git('count-objects', '-v')
    error = assert_raises(Shaka::Error) { publish(dry_run: true) }
    assert_includes error.message, 'fetch main and rerun'
    assert_equal objects, git('count-objects', '-v')
    assert_equal %i[push_tag push_gem create_release], publish
  end

  def test_refuses_a_missing_lightweight_or_moved_candidate_tag
    advance_main
    assert_refused 'remote candidate tag v1.2.0.rc.1 is missing or not annotated'
    push_annotated_tag(name: 'v1.2.0.rc.1', annotated: false)
    assert_refused 'remote candidate tag v1.2.0.rc.1 is missing or not annotated'
    git('push', '-q', 'origin', ':refs/tags/v1.2.0.rc.1')
    git('tag', '-d', 'v1.2.0.rc.1')
    push_annotated_tag(name: 'v1.2.0.rc.1')
    assert_refused 'names'
    assert_empty Dir.children(@state)
  end

  def test_refuses_an_approval_whose_comparison_does_not_fit_its_candidate
    { 'invalid candidate comparison' => { 'candidate_comparison' => 'passed' },
      'pair a candidate' => { 'candidate_comparison' => { 'status' => 'skipped' } },
      'invalid candidate' => { 'candidate' => false },
      'lacks the comparison link' => { 'candidate_comparison' => { 'status' => 'passed' } } }.each do |message, change|
      @approval = candidate_approval(**change)
      assert_refused message
    end
    @approval = write_approval('1.2.0', 'candidate_comparison' => { 'status' => 'passed' })
    assert_refused 'pair a candidate'
    assert_empty Dir.children(@state)
  end

  def test_refuses_a_candidate_that_main_does_not_contain
    git('checkout', '-q', '-b', 'side')
    advance_main_on_side_branch
    @commit = git('rev-parse', 'HEAD').strip
    @approval = candidate_approval
    push_annotated_tag(name: 'v1.2.0.rc.1')
    assert_refused 'is not on remote main'
  end

  def test_refuses_a_shallow_checkout_with_a_way_to_recover
    push_annotated_tag(name: 'v1.2.0.rc.1')
    File.write(File.join(@root, '.git/shallow'), "#{@commit}\n")
    assert_refused 'git fetch --unshallow'
  end

  def test_refuses_a_candidate_for_another_version
    @approval = candidate_approval('candidate' => 'v1.3.0.rc.1')
    assert_refused 'candidate v1.3.0.rc.1 does not match version 1.2.0'
  end

  private

  def merge_from_another_checkout
    other = File.join(@directory, 'other')
    git('clone', '-q', File.join(@directory, 'origin.git'), other)
    git('-C', other, '-c', 'user.name=T', '-c', 'user.email=t@example.com', 'commit', '-q', '--allow-empty',
        '-m', 'Merge')
    git('-C', other, 'push', '-q', 'origin', 'HEAD:refs/heads/main')
  end

  def candidate_approval(**change)
    comparison = { 'status' => 'passed', 'evidence' => 'https://example.com/notes' }
    write_approval('1.2.0', 'candidate' => 'v1.2.0.rc.1', 'candidate_comparison' => comparison, **change)
  end

  def advance_main_on_side_branch
    File.write(File.join(@root, 'README.md'), "side\n")
    commit('Side')
  end
end
