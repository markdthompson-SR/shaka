# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'tmpdir'
require 'shaka/finish/command'
require_relative 'finish_command_test'

# Verifies `shaka finish` reads PR metadata via GraphQL so older `gh` CLIs (such as 2.45.0) work.
class FinishReadsTest < Minitest::Test
  include FinishCommandCapture

  STATUS = FinishTest::STATUS
  PULL = FinishTest::PULL
  HEAD = FinishTest::HEAD
  BASE = FinishTest::BASE
  ISSUE = FinishTest::ISSUE
  ERROR_RESPONSES = [
    [{ 'errors' => [{ 'message' => 'Could not resolve to a PullRequest with the number of 7.' }] },
     'Could not resolve to a PullRequest'],
    [{ 'data' => { 'repository' => { 'pullRequest' => nil } } }, 'GitHub did not return the pull request'],
    [{ 'data' => [] }, 'GitHub did not return the pull request'],
    [[], 'unexpected response']
  ].freeze

  def test_sends_graphql_query_instead_of_gh_pr_view
    request = nil
    runner = older_gh_runner(PULL) { |argv, stdin_data| request = [argv, JSON.parse(stdin_data)] }

    _output, status = capture { Shaka::Finish::Command.run(%w[acme/app 7], runner:) }

    assert_equal [0, %w[gh api graphql --method POST --input -]], [status, request.first]
    assert_equal({ 'owner' => 'acme', 'name' => 'app', 'number' => 7 }, request.last.fetch('variables'))
    assert_includes request.last.fetch('query'), 'baseRefOid'
    assert_includes request.last.fetch('query'), 'closingIssuesReferences'
  end

  def test_normalizes_graphql_connections_and_drops_nil_nodes
    pull = PULL.merge('labels' => { 'nodes' => [{ 'name' => 'ready-for-shaka' }, nil] },
                      'closingIssuesReferences' => { 'nodes' => [{ 'number' => 3, 'url' => ISSUE }, nil] })

    output, status = capture { Shaka::Finish::Command.run(%w[acme/app 7], runner: older_gh_runner(pull)) }

    assert_equal 0, status, @stderr.string
    plan = JSON.parse(output)
    assert_equal [HEAD, 'main', BASE, true], plan.values_at('head', 'base', 'base_head', 'requested_by_label')
    assert_equal [{ 'number' => 3, 'url' => ISSUE }], plan.fetch('linked_issues')
  end

  def test_handles_deleted_head_repository_and_empty_connections
    pull = PULL.merge('headRepository' => nil, 'headRepositoryOwner' => nil,
                      'labels' => { 'nodes' => [] }, 'closingIssuesReferences' => { 'nodes' => [] })

    output, status = capture { Shaka::Finish::Command.run(%w[acme/app 7], runner: older_gh_runner(pull)) }

    assert_equal 0, status, @stderr.string
    plan = JSON.parse(output)
    assert_equal [false, [], false], [plan.dig('fixes', 'push'), plan.fetch('linked_issues'),
                                      plan.fetch('requested_by_label')]
  end

  def test_refuses_graphql_errors_missing_pull_request_and_unexpected_response
    ERROR_RESPONSES.each do |payload, expected_error|
      runner = ->(_argv, **) { [JSON.generate(payload), '', STATUS.new(0)] }

      _output, status = capture { Shaka::Finish::Command.run(%w[acme/app 7], runner:) }

      assert_equal 1, status
      assert_includes @stderr.string, expected_error
    end
  end

  def test_cli_boundary_succeeds_with_older_gh_stub_on_path
    skip 'The stand-in gh command is a POSIX shell script' if Gem.win_platform?
    Dir.mktmpdir do |directory|
      checkout, path = older_gh_environment(directory)
      output, error, status = Open3.capture3({ 'PATH' => path }, *SHAKA_COMMAND, 'finish', 'acme/app', '7',
                                             '--root', checkout)

      assert_predicate status, :success?, error
      assert_equal [HEAD, BASE, [{ 'number' => 3, 'url' => ISSUE }]],
                   JSON.parse(output).values_at('head', 'base_head', 'linked_issues')
    end
  end

  private

  def older_gh_runner(pull, &on_graphql)
    base = finish_runner(pull)
    lambda do |argv, stdin_data:|
      next ['', 'Unknown JSON field: "baseRefOid"', STATUS.new(1)] if argv[1, 2] == %w[pr view]
      next [JSON.generate(graphql_pull(pull)), '', STATUS.new(0)] if argv[1, 2] == %w[api graphql] &&
                                                                     (on_graphql&.call(argv, stdin_data) || true)

      base.call(argv, stdin_data:)
    end
  end

  def older_gh_environment(directory)
    checkout = File.join(directory, 'checkout')
    bin = File.join(directory, 'bin')
    FileUtils.mkdir_p([checkout, bin])
    system(TEST_GIT, 'init', '-q', checkout, exception: true)
    install_older_gh(File.join(bin, 'gh'))
    [checkout, [bin, ENV.fetch('PATH')].join(File::PATH_SEPARATOR)]
  end

  def install_older_gh(path)
    File.write(path, older_gh_script(JSON.generate(graphql_pull(PULL))))
    File.chmod(0o755, path)
  end

  def older_gh_script(payload)
    <<~SH
      #!/bin/sh
      case "$1$2" in
        prview) echo 'Unknown JSON field: "baseRefOid"' >&2; exit 1 ;;
        apigraphql) cat >/dev/null; echo '#{payload}' ;;
        repo*) echo '{"defaultBranchRef":{"name":"main"}}' ;;
        *files*) echo '[{"filename":"app.rb","status":"modified"}]' ;;
        *matching-refs*) echo '[]' ;;
        *check-runs*) echo '{"total_count":0,"check_runs":[]}' ;;
        *status*) echo '{"sha":"#{HEAD}","total_count":0,"statuses":[]}' ;;
        *) echo "unexpected gh call: $*" >&2; exit 1 ;;
      esac
    SH
  end
end
