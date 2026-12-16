# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/release_prepare_inputs'

# prepare releases a tagged candidate after main moves on, given a link to the maintainer's
# comparison notes, or an explicit skip. Each case builds a gem in a child process.
class ReleasePrepareCandidateTest < Minitest::Test
  include ReleasePreflightHelpers
  include ReleasePrepareInputs

  CANDIDATE = 'v0.2.0.rc.1'
  NOTES = 'https://github.com/shakacode/shaka/issues/1404#issuecomment-1'

  def setup
    super
    release_version_tagged_as_candidate
    advance_main
  end

  def test_approves_the_candidate_commit_with_its_comparison_link_after_main_moved
    approval = prepare('--skip-behavior-gate', '--comparison', NOTES)
    assert_equal [@head, '0.2.0', CANDIDATE], approval.values_at('commit', 'version', 'candidate')
    assert_equal({ 'status' => 'passed', 'evidence' => NOTES }, approval.fetch('candidate_comparison'))
    assert_includes @output, "Read the comparison notes before approving: #{NOTES}"
  end

  def test_finds_the_newest_candidate_tag_on_the_commit
    tag('v0.2.0.rc.2', @head)
    tag('v0.2.0.rc.3', 'main', annotated: false)
    assert_equal 'v0.2.0.rc.2', prepare('--skip-behavior-gate', '--comparison', NOTES).fetch('candidate')
  end

  def test_skipping_the_comparison_still_requires_main
    assert_refused_prepare('commit differs from remote main', '--skip-behavior-gate')
  end

  def test_refuses_without_exactly_one_comparison_choice
    @no_comparison_choice = true
    choice = '--comparison or --skip-candidate-comparison'
    assert_refused_prepare(choice, '--skip-behavior-gate')
    assert_refused_prepare(choice, '--skip-behavior-gate', '--skip-candidate-comparison', '--comparison', NOTES)
  end

  def test_refuses_a_comparison_that_is_not_an_https_link
    ['see the notes', 'https://...', 'http://example.com/notes', 'https://example.com:65536/notes'].each do |link|
      assert_refused_prepare('needs an https link', '--skip-behavior-gate', '--comparison', link)
    end
  end

  def test_refuses_a_commit_without_a_candidate_tag_and_says_how_to_add_one
    execute('git', 'checkout', '-q', 'main')
    assert_refused_prepare('tag the candidate, push the tag, and rerun', '--skip-behavior-gate',
                           '--comparison', NOTES)
  end

  private

  # The fixture commit as a final version, tagged as its first candidate.
  def release_version_tagged_as_candidate
    File.write(File.join(@root, 'skills/shaka/lib/shaka/version.rb'), "module Shaka\n  VERSION = '0.2.0'\nend\n")
    File.write(File.join(@root, 'CHANGELOG.md'),
               "# Changelog\n\n## [0.2.0]\n\nA tested release.\n\n[0.2.0]: https://example.com/release\n")
    commit('Version 0.2.0')
    @head = execute('git', 'rev-parse', 'HEAD').strip
    execute('git', 'push', '-q', 'origin', 'HEAD:refs/heads/main')
    tag(CANDIDATE, @head)
    write_validation
  end

  def advance_main
    commit('After the candidate', '--allow-empty')
    execute('git', 'push', '-q', 'origin', 'HEAD:refs/heads/main')
    execute('git', 'checkout', '-q', @head)
  end

  def tag(name, target, annotated: true)
    execute('git', '-c', 'user.name=T', '-c', 'user.email=t@example.com', 'tag',
            *(['-a', '-m', 'Candidate'] if annotated), name, target)
    execute('git', 'push', '-q', 'origin', "refs/tags/#{name}")
  end

  def commit(message, *)
    execute('git', 'add', '.')
    execute('git', '-c', 'user.name=Release Test', '-c', 'user.email=test@example.com', 'commit', *, '-qm', message)
  end
end
