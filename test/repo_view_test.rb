# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'open3'
require 'shaka/repo_view'

# shaka repo view reports the repository facts as gh repo view does, and reads them over REST only when GitHub
# refuses GraphQL.
class RepoViewTest < Minitest::Test
  Status = Struct.new(:exitstatus) do
    def success? = exitstatus.zero?
  end

  REFUSED = "HTTP 403: GitHub GraphQL is not available from Claude Code sessions (https://api.github.com/graphql)\n"
  FACTS = { 'nameWithOwner' => 'owner/repo', 'owner' => { 'login' => 'owner' }, 'visibility' => 'PUBLIC',
            'defaultBranchRef' => { 'name' => 'main' } }.freeze
  GH = FACTS.merge('owner' => { 'id' => 'O_1', 'login' => 'owner' })
  REST = { 'full_name' => 'owner/repo', 'owner' => { 'login' => 'owner', 'id' => 1 }, 'visibility' => 'public',
           'default_branch' => 'main', 'private' => false }.freeze

  def runner(*replies)
    @calls = []
    lambda do |argv, stdin_data:|
      @calls << argv
      _ = stdin_data
      replies.shift || raise('Unexpected request')
    end
  end

  def run_view(*replies, args: ['owner/repo'])
    status = nil
    out, err = capture_io { status = Shaka::RepoView.run(args.dup, runner: runner(*replies)) }
    [status, out.empty? ? nil : JSON.parse(out), err]
  end

  def test_gh_reports_the_facts_in_its_own_shape
    status, result, = run_view([JSON.generate(GH), '', Status.new(0)])

    assert_equal 0, status
    assert_equal FACTS.merge('readOver' => 'graphql'), result
    assert_equal ['gh', 'repo', 'view', 'owner/repo', '--json', 'nameWithOwner,owner,visibility,defaultBranchRef'],
                 @calls.first
  end

  def test_a_graphql_refusal_reads_the_same_facts_over_rest
    status, result, = run_view(['', REFUSED, Status.new(1)], [JSON.generate(REST), '', Status.new(0)])

    assert_equal 0, status
    assert_equal FACTS.merge('readOver' => 'rest'), result
    assert_equal %w[gh api --hostname github.com repos/owner/repo], @calls.last
  end

  def test_another_gh_failure_is_reported_with_its_reason_and_no_rest_read
    status, _, err = run_view(['', "GraphQL: Could not resolve to a Repository (HTTP 404)\n", Status.new(1)])

    assert_equal 1, status
    assert_includes err, 'gh repo view failed (exit 1): GraphQL: Could not resolve to a Repository (HTTP 404)'
    assert_equal 1, @calls.size
  end

  def test_a_failed_rest_read_names_githubs_reason
    _, _, err = run_view(['', REFUSED, Status.new(1)], ['', "gh: Not Found (HTTP 404)\n", Status.new(1)])

    assert_includes err, 'reading the repository over REST failed (exit 1): gh: Not Found (HTTP 404)'
  end

  def test_a_missing_fact_is_refused_rather_than_reported_empty
    [REST.except('visibility'), REST.except('default_branch'), REST.merge('owner' => nil)].each do |reply|
      status, _, err = run_view(['', REFUSED, Status.new(1)], [JSON.generate(reply), '', Status.new(0)])
      assert_equal 1, status, reply.inspect
      assert_includes err, 'did not report the name, owner, visibility, and default branch'
    end
  end

  def test_a_bad_repository_argument_is_refused_before_contacting_github
    [[], %w[owner], %w[owner/repo extra], %w[owner/..], %w[-R/repo]].each do |args|
      status, _, err = run_view(args:)
      assert_equal 1, status, args.inspect
      assert_match(%r{Expected one OWNER/REPO argument|invalid option}, err)
    end
    assert_empty @calls
  end

  def test_a_repository_name_may_start_with_a_hyphen
    run_view([JSON.generate(GH.merge('nameWithOwner' => 'owner/-x')), '', Status.new(0)], args: ['owner/-x'])

    assert_equal ['gh', 'repo', 'view', 'owner/-x', '--json', 'nameWithOwner,owner,visibility,defaultBranchRef'],
                 @calls.first
  end

  def test_the_helper_dispatches_repo_view
    output, status = Open3.capture2e(*SHAKA_COMMAND, 'repo', 'view', '--help', chdir: File.expand_path('..', __dir__))

    assert_predicate status, :success?, output
    assert_includes output, Shaka::RepoView::USAGE
  end
end
