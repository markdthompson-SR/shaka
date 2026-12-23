# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'repository_fixture'
require_relative 'cli_opening_check_fakes'
require_relative 'support/in_process_cli'
require 'json'
require 'shaka/publication/merge_warning_region'

module CliDescriptionDecisionsRun
  def run_description(dir, root:, env: {}, decisions: true, ref: fixture_ref(root))
    @decisions = decisions == true ? ['Which base?'] : decisions
    write_fake_commands(dir)
    content = File.join(dir, 'content.json')
    File.write(content, JSON.generate(description_content))
    options = ['--root', root, '--content-file', content, '--ref', ref]
    InProcessCli.run('description', 'owner/repo', '1', *options,
                     env: { 'PATH' => FakeCommand.path(dir), 'HOME' => dir }.merge(env))
  end

  def assert_decisions_cleared(dir, root, env)
    output, error, status = run_description(dir, root:, decisions: [], env:)
    assert_predicate status, :success?, error
    refute_includes File.read(File.join(dir, 'published.md')), 'shaka:decisions'
    assert_equal 'deleted', File.read(File.join(dir, 'released')).strip
    assert_equal 'released', JSON.parse(output).dig('attention', 'state')
  end

  def description_content
    content = super
    content['decisions'] = @decisions if @decisions
    content
  end
end

class CliDescriptionDecisionsTest < Minitest::Test
  include RepositoryConfigTestHelpers
  include CliOpeningCheckFakes
  include CliDescriptionDecisionsRun

  COMMAND = SHAKA_COMMAND
  ROOT = File.expand_path('..', __dir__)
  SUMMARY = 'Decisions stay with the label.'

  def test_description_applies_awaiting_answer_when_decisions_are_present
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        output, error, status = run_description(dir, root:)

        assert_predicate status, :success?, error
        assert_includes File.read(File.join(dir, 'published.md')), '## Decisions to make'
        assert_equal 'awaiting-answer', File.read(File.join(dir, 'labeled')).strip
        assert_equal ['awaiting-answer'], JSON.parse(output).dig('attention', 'labels')
      end
    end
  end

  def test_description_refuses_decisions_on_a_closed_pull_request_before_writing
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        _output, error, status = run_description(dir, root:, env: { 'PR_STATE' => 'CLOSED' })

        refute_predicate status, :success?
        assert_includes error, 'not open'
        refute_path_exists File.join(dir, 'published.md')
        refute_path_exists File.join(dir, 'labeled')
      end
    end
  end

  def test_description_refuses_decisions_while_awaiting_merge_approval
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        env = { 'PR_LABEL' => 'awaiting-merge-approval' }
        _output, error, status = run_description(dir, root:, env:)

        refute_predicate status, :success?
        assert_includes error, 'awaiting-merge-approval'
        refute_path_exists File.join(dir, 'published.md')
      end
    end
  end

  def test_description_does_not_label_when_a_decision_is_blank
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        _output, error, status = run_description(dir, root:, decisions: ['  '])

        refute_predicate status, :success?
        assert_includes error, 'decision'
        refute_path_exists File.join(dir, 'published.md')
        refute_path_exists File.join(dir, 'labeled')
      end
    end
  end

  def test_description_refuses_to_drop_decisions_that_are_already_published
    body = "<!-- shaka:decisions -->\n## Decisions to make\n\n- Which base?\n"
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        _output, error, status = run_description(dir, root:, decisions: false, env: { 'EXISTING_BODY' => body })

        refute_predicate status, :success?
        assert_includes error, 'empty list'
        refute_path_exists File.join(dir, 'published.md')
      end
    end
  end

  def test_description_without_decisions_does_not_touch_labels
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        _output, error, status = run_description(dir, root:, decisions: false)

        assert_predicate status, :success?, error
        log = File.read(File.join(dir, 'gh-log'))
        refute_includes log, 'labels'
        refute_path_exists File.join(dir, 'labeled')
      end
    end
  end

  def test_an_empty_decisions_list_removes_the_section_and_the_label
    prior = "<!-- shaka:begin -->\n<!-- shaka:decisions -->\n<!-- shaka:end -->\n"
    env = { 'EXISTING_BODY' => prior, 'PR_LABEL' => 'awaiting-answer' }
    with_repository do |root|
      commit(root)
      Dir.mktmpdir { |dir| assert_decisions_cleared(dir, root, env) }
    end
  end

  private

  def fake_gh = DESCRIPTION_GH
end

class CliDescriptionQaDecisionsTest < Minitest::Test
  include RepositoryConfigTestHelpers
  include CliOpeningCheckFakes
  include CliDescriptionDecisionsRun

  COMMAND = SHAKA_COMMAND
  SUMMARY = 'Published decisions retain the QA hold when policy is unavailable.'

  def test_description_keeps_qa_status_when_git_is_unavailable_to_publication
    with_repository do |root|
      commit(root)
      Dir.mktmpdir { |dir| assert_qa_without_vetted_git(root, dir) }
    end
  end

  def test_an_unavailable_ref_leaves_the_qa_status_in_place_when_saving_the_body
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        env = { 'PR_LABEL' => 'awaiting-qa', 'PR_QA_RECORDED' => '1' }
        _output, error, status = run_description(dir, root:, decisions: [], env:, ref: 'missing-ref')

        assert_predicate status, :success?, error
        assert_path_exists File.join(dir, 'published.md')
        refute_path_exists File.join(dir, 'released')
      end
    end
  end

  private

  def assert_qa_without_vetted_git(root, dir)
    write_executable(root, 'git-fixture', "File.write(File.join(ENV.fetch('HOME'), 'unvetted-git-used'), '')\nexit 1")
    File.write(File.join(dir, 'git'), "#!#{File.join(root, 'git-fixture')}\n", perm: 0o755)
    env = { 'PR_LABEL' => 'awaiting-qa', 'PR_QA_RECORDED' => '1' }
    _output, error, status = run_description(dir, root:, env:)

    assert_predicate status, :success?, error
    assert_equal 'awaiting-answer', File.read(File.join(dir, 'labeled'))
    assert_path_exists File.join(dir, 'published.md')
    refute_path_exists File.join(dir, 'unvetted-git-used')
    refute_path_exists File.join(dir, 'released')
  end

  def fake_gh = DESCRIPTION_GH
end

class CliDescriptionDecisionsUnderMergeTest < Minitest::Test
  include RepositoryConfigTestHelpers
  include CliOpeningCheckFakes
  include CliDescriptionDecisionsRun

  COMMAND = SHAKA_COMMAND
  ROOT = File.expand_path('..', __dir__)
  SUMMARY = 'Decisions stay with the label.'

  def test_description_refuses_decisions_while_this_heads_checkpoint_recommends_merge
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        _output, error, status = run_description(dir, root:, env: { 'PR_COMMENTS' => merge_checkpoint })

        refute_predicate status, :success?
        assert_includes error, 'Merge after maintainer decision'
        refute_path_exists File.join(dir, 'published.md')
        refute_path_exists File.join(dir, 'labeled')
      end
    end
  end

  private

  def merge_checkpoint
    body = "<!-- shaka:reply:post-implementation-ccccccc-abc12345 -->\nReport\n\n" \
           "<!-- shaka:post-implementation-disposition Merge -->\n" \
           "<!-- shaka:post-implementation #{'c' * 40} ready -->"
    JSON.generate([{ 'id' => 1, 'created_at' => '2026-10-29T18:33:08Z', 'user' => { 'login' => 'agent' },
                     'body' => body }])
  end

  def fake_gh = DESCRIPTION_GH
end

class CliDescriptionMergedDecisionsTest < Minitest::Test
  include RepositoryConfigTestHelpers
  include CliOpeningCheckFakes
  include CliDescriptionDecisionsRun

  COMMAND = SHAKA_COMMAND
  ROOT = File.expand_path('..', __dir__)
  SUMMARY = 'Decisions stay with the label.'

  def test_a_merge_answers_the_waiting_decision_and_clears_its_banner
    env = { 'EXISTING_BODY' => waiting_body, 'PR_LABEL' => 'awaiting-answer', 'PR_MERGED' => 'true' }
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        assert_decisions_cleared(dir, root, env)
        refute_includes File.read(File.join(dir, 'published.md')), Shaka::MergeWarningRegion::OPEN
      end
    end
  end

  def test_an_unmerged_pull_request_still_needs_the_waiting_decision
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        _output, error, status = run_description(dir, root:, decisions: [], env: { 'EXISTING_BODY' => waiting_body })

        refute_predicate status, :success?
        assert_includes error, 'waits for a maintainer decision'
        refute_path_exists File.join(dir, 'published.md')
      end
    end
  end

  private

  def waiting_body
    region = Shaka::MergeWarningRegion
    head = 'c' * 40
    "#{region::OPEN}\n#{region::AWAITING_MARKER}\n> **#{region::AWAITING.first}**\n>\n> Reason.\n>\n" \
      '> [Final review report](https://github.com/owner/repo/pull/1#issuecomment-1) · ' \
      "Head [`#{head[0, 7]}`](https://github.com/owner/repo/commit/#{head}). Passing checks.\n" \
      "#{region::CLOSE}\n\n<!-- shaka:begin -->\n<!-- shaka:decisions -->\n<!-- shaka:end -->\n"
  end

  def fake_gh = DESCRIPTION_GH
end

DESCRIPTION_GH = <<~'RUBY'
  require 'json'
  raw = STDIN.read
  request = raw.empty? ? {} : JSON.parse(raw)
  File.open(File.join(ENV.fetch('HOME'), 'gh-log'), 'a') { |file| file.puts ARGV.inspect }
  path = ARGV[1].to_s
  case path
  when 'repos/owner/repo/pulls/1'
    if ARGV.include?('PATCH')
      abort 'description refused' if ENV['REFUSE_DESCRIPTION']
      File.write(File.join(ENV.fetch('HOME'), 'published.md'), request.fetch('body'))
      stored = ENV['CLOUD'] ? { 'body_html' => '<table></table>' * 10 } : {}
      puts JSON.generate(request.merge(stored))
    else
      puts JSON.generate('number' => 1, 'state' => ENV.fetch('PR_STATE', 'OPEN').downcase,
                         'body' => ENV.fetch('EXISTING_BODY', ''),
                         'created_at' => ENV.fetch('PR_CREATED_AT', '2026-10-18T08:00:00Z'),
                         'head' => { 'sha' => 'c' * 40, 'repo' => { 'full_name' => ENV.fetch('PR_HEAD_REPO', 'owner/repo') } },
                         'base' => { 'ref' => 'main', 'repo' => { 'full_name' => 'owner/repo' } }, 'changed_files' => 0,
                         'merged' => ENV['PR_MERGED'] == 'true')
    end
  when %r{pulls/1/files\?} then puts '[]'
  when 'repos/owner/repo/git/matching-refs/shaka/qa-required/1/decision'
    record = { 'ref' => 'refs/shaka/qa-required/1/decision', 'object' => { 'type' => 'commit', 'sha' => 'b' * 40 } }
    puts JSON.generate(ENV['PR_QA_RECORDED'] ? [record] : [])
  when %r{issues/1/comments\?}
    posted = File.join(ENV.fetch('HOME'), 'timings-posted.md')
    comments = JSON.parse(ENV.fetch('PR_COMMENTS', '[]'))
    if File.exist?(posted)
      comments += [{ 'id' => 77, 'html_url' => 'https://github.com/owner/repo/pull/1#issuecomment-77',
                     'user' => { 'login' => 'agent' }, 'body' => File.read(posted) }]
    end
    puts JSON.generate(comments)
  when 'repos/owner/repo/issues/1/comments'
    abort "unexpected gh request: #{ARGV.inspect}" unless ENV['TIMINGS_COMMENT'] && ARGV.include?('POST')
    File.write(File.join(ENV.fetch('HOME'), 'timings-posted.md'), request.fetch('body'))
    puts JSON.generate('id' => 77, 'html_url' => 'https://github.com/owner/repo/pull/1#issuecomment-77',
                       'body' => request.fetch('body'))
  when %r{\Arepos/owner/repo/issues/comments/(\d+)\z}
    abort "unexpected gh request: #{ARGV.inspect}" unless ENV['TIMINGS_COMMENT']
    id = Regexp.last_match(1).to_i
    if ARGV.include?('GET')
      abort 'comment read refused' if ENV['TIMINGS_COMMENT'] == 'refuse-read'
      known = JSON.parse(ENV.fetch('PR_COMMENTS', '[]')).find { it['id'] == id }
      puts JSON.generate('id' => id, 'body' => ENV.fetch('COMMENT_GET_BODY') { known.to_h['body'].to_s })
    else
      abort 'timings edit refused' if ENV['TIMINGS_COMMENT'] == 'refuse-edit'
      File.write(File.join(ENV.fetch('HOME'), 'timings.md'), request.fetch('body'))
      puts JSON.generate('id' => id, 'html_url' => "https://github.com/owner/repo/pull/1#issuecomment-#{id}",
                         'body' => request.fetch('body'))
    end
  when 'user'
    abort 'viewer refused' if ENV['TIMINGS_COMMENT'] == 'refuse-viewer'
    puts JSON.generate('login' => 'agent')
  when 'checks' then puts ENV.fetch('PR_CHECKS') { abort 'no checks' }
  when %r{rules/branches/} then puts '[]'
  when 'markdown'
    abort 'gh: This GitHub API path is not available (HTTP 403)' if ENV['CLOUD']
    broken = ENV['BROKEN_COMMENT_TABLES'] && request['text'].to_s.include?('shaka:timings-rendered')
    puts JSON.generate(broken ? '<p></p>' : '<table></table>' * 10)
  when 'graphql'
    abort 'gh: GitHub GraphQL is not available from Claude Code sessions (HTTP 403)' if ENV['CLOUD']
    if request['query'].to_s.include?('timelineItems')
      waited = { '__typename' => 'LabeledEvent', 'createdAt' => '2026-10-18T08:10:00Z',
                 'label' => { 'name' => 'awaiting-answer' } }
      items = { 'pageInfo' => { 'hasNextPage' => false }, 'nodes' => [waited] }
      commits = JSON.parse(ENV.fetch('PR_COMMITS', '[]'))
      first = commits.first(1).map { |node| { 'commit' => node['commit'].slice('committedDate') } }
      pull = { 'createdAt' => ENV.fetch('PR_TIMELINE_OPENED', '2026-10-18T08:00:00Z'), 'firstCommit' => { 'nodes' => first },
               'commits' => { 'nodes' => commits }, 'timelineItems' => items }
      puts JSON.generate('data' => { 'repository' => { 'pullRequest' => pull } })
    else
      state = ENV.fetch('PR_STATE', 'OPEN')
      puts JSON.generate('data' => { 'repository' => { 'pullRequest' => { 'state' => state, 'baseRefName' => 'main' } } })
    end
  when %r{issues/1/labels\?}
    name = ENV['PR_LABEL'].to_s
    edited = File.exist?(File.join(ENV.fetch('HOME'), 'timings.md'))
    name = ENV['LABEL_AFTER_EDIT'].to_s if ENV['LABEL_AFTER_EDIT'] && edited
    puts JSON.generate(name.empty? ? [] : [{ 'name' => name }])
  when %r{issues/1/labels\z}
    abort 'label refused' if ENV['REFUSE_LABEL']
    File.write(File.join(ENV.fetch('HOME'), 'labeled'), request.fetch('labels').join(','))
    puts JSON.generate([{ 'name' => 'awaiting-answer' }])
  when %r{issues/1/labels/}
    abort "unexpected label write: #{ARGV.inspect}" unless ARGV.include?('DELETE')

    File.write(File.join(ENV.fetch('HOME'), 'released'), 'deleted')
    puts '[]'
  when 'repos/owner/repo/labels/awaiting-answer'
    puts JSON.generate('name' => 'awaiting-answer')
  else
    abort "unexpected gh request: #{ARGV.inspect} #{raw}"
  end
RUBY

# Where GitHub refuses GraphQL and its renderer, as in Claude Code cloud sessions, decisions still label the PR.
class CliDescriptionDecisionsCloudTest < Minitest::Test
  include RepositoryConfigTestHelpers
  include CliOpeningCheckFakes
  include CliDescriptionDecisionsRun

  COMMAND = SHAKA_COMMAND
  ROOT = File.expand_path('..', __dir__)
  SUMMARY = 'Decisions stay with the label.'
  CLOUD = { 'CLOUD' => '1' }.freeze

  def test_decisions_label_the_pull_request_read_over_rest
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        _output, error, status = run_description(dir, root:, env: CLOUD)

        assert_predicate status, :success?, error
        assert_equal 'awaiting-answer', File.read(File.join(dir, 'labeled')).strip
      end
    end
  end

  def test_a_closed_pull_request_still_refuses_decisions_before_writing
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        _output, error, status = run_description(dir, root:, env: CLOUD.merge('PR_STATE' => 'CLOSED'))

        assert_includes error, 'not open'
        refute_predicate status, :success?
        refute_path_exists File.join(dir, 'published.md')
      end
    end
  end

  private

  def fake_gh = DESCRIPTION_GH
end
