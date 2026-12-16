# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'finish_test'

# Where a finish's fix commits may go: only onto a same-repository PR's own branch, named plainly, never the
# default branch, and only through a push URL naming that repository.
class FinishFixesTest < Minitest::Test
  PULL = FinishTest::PULL

  def plan(pull = PULL, default_branch: 'main') = Shaka::Finish.new(pull, default_branch:).plan

  def test_fixes_go_on_a_same_repository_prs_own_branch
    assert_equal({ 'push' => true, 'repository' => 'acme/app', 'branch' => 'pi/fix-login' }, plan.fetch('fixes'))
  end

  # A fork's code never runs locally, even with maintainer edits allowed, so its fixes are described instead.
  def test_fixes_on_a_fork_are_reported_instead_of_pushed
    fork = PULL.merge('isCrossRepository' => true, 'maintainerCanModify' => true,
                      'headRepositoryOwner' => { 'login' => 'someone' })

    fixes = plan(fork).fetch('fixes')

    refute fixes['push']
    assert_includes fixes['reason'], 'fork'
  end

  def test_fixes_are_reported_when_the_branch_cannot_be_pushed_safely
    assert_reported 'gone', plan(PULL.merge('headRepository' => nil))
    assert_reported 'unknown', plan(default_branch: nil)
    assert_reported 'default branch', plan(PULL.merge('headRefName' => 'main', 'baseRefName' => 'release'))
    ['-upload-pack=x', 'a/../b', "pi/x\nmain", 'pi/x.lock'].each do |name|
      assert_reported 'characters', plan(PULL.merge('headRefName' => name))
    end
  end

  def test_a_push_url_names_the_head_repository_only_on_github_com
    named = %w[https://github.com/acme/app https://github.com/acme/app.git https://github.com/Acme/App/
               git@github.com:acme/app.git ssh://git@github.com/acme/app ssh://git@github.com:22/acme/app.git
               https://x-access-token:secret@github.com/acme/app.git]
    other = %w[https://github.com/acme/app-old https://github.com/other/app https://github.com.evil.com/acme/app
               https://github.com@evil.com/acme/app https://evil.com/github.com/acme/app
               git@github.com:acme/app/extra /tmp/acme/app.git http://github.com/acme/app]

    named.each { |url| assert Shaka::Finish.names_repository?(url, 'acme/app'), url }
    other.each { |url| refute Shaka::Finish.names_repository?(url, 'acme/app'), url }
    refute Shaka::Finish.names_repository?("https://github.com/acme/app\n", 'acme/app')
  end

  private

  def assert_reported(words, result)
    fixes = result.fetch('fixes')

    refute fixes['push'], words
    assert_includes fixes['reason'], words
    assert_includes fixes['reason'], 'Describe each fix'
  end
end
