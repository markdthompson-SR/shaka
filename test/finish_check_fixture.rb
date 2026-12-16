# frozen_string_literal: true

require_relative 'test_helper'
require 'shaka/finish_check'

# A PR, its comments, and its repository's trust list as FinishCheck reads them.
module FinishCheckFixture
  HEAD = 'a' * 40
  BASE = 'b' * 40
  URL = 'https://github.com/owner/repo/pull/7'
  REGION = "Author text\n<!-- shaka:begin -->\nShaka description\n<!-- shaka:end -->\n"
  # Current repository permissions; anyone else reads.
  WRITERS = { 'dev' => 'write', 'maintainer' => 'admin' }.freeze
  # The template's exempt authors.
  EXEMPT = ['dependabot[bot]'].freeze
  TRUSTED = "trusted_users: [Maintainer]\ntrusted_bots: [claude]\n"

  # Answers the reads FinishCheck makes and records the statuses it writes.
  class FakeGitHub
    attr_reader :repository, :number, :statuses

    def initialize(pull:, comments:, number: 7, fail_comments: false)
      @repository = 'owner/repo'
      @number = number
      @pull = pull
      @comments = comments
      @fail_comments = fail_comments
      @statuses = []
    end

    def api(path, method: 'GET', fields: {})
      return post(path, fields) if method == 'POST'
      return permission(URI.decode_www_form_component(path[%r{collaborators/(.+)/permission}, 1])) if
        path.include?('/collaborators/')
      raise "unexpected read #{path}" unless path == "repos/owner/repo/pulls/#{@number}"
      raise Shaka::Error, 'PR read failed.' unless @pull

      @pull
    end

    attr_writer :fail_permission, :failing_posts

    def post(path, fields)
      @failing_posts = @failing_posts.to_i - 1
      raise Shaka::Error, 'Status write failed.' if @failing_posts >= 0

      @statuses << [path, fields]
      {}
    end

    def permission(login)
      raise Shaka::Error, 'Permission lookup failed.' if @fail_permission

      { 'permission' => WRITERS.fetch(login, login.end_with?('[bot]') ? 'none' : 'read') }
    end

    def issue_comments
      raise Shaka::Error, 'Comment listing failed.' if @fail_comments

      @comments
    end

    def graphql(query, **)
      return { 'repository' => { 'defaultBranchRef' => { 'target' => { 'oid' => BASE } } } } if
        query.include?('defaultBranchRef')

      { 'repository' => { 'object' => { '__typename' => 'Blob', 'text' => TRUSTED, 'byteSize' => TRUSTED.bytesize,
                                        'isBinary' => false, 'isTruncated' => false } } }
    end
  end

  def pull_data(author: 'dev', body: REGION, fork: false, head: HEAD, state: 'open')
    { 'html_url' => URL, 'state' => state, 'body' => body, 'user' => { 'login' => author },
      'head' => { 'sha' => head, 'repo' => { 'full_name' => fork ? 'dev/repo' : 'owner/repo' } },
      'base' => { 'repo' => { 'full_name' => 'owner/repo' } } }
  end

  def checkpoint(state = 'ready', author: 'dev', head: HEAD, id: 1)
    { 'id' => id, 'created_at' => "2026-12-01T00:00:0#{id}Z", 'user' => { 'login' => author },
      'html_url' => "#{URL}#issuecomment-#{id}",
      'body' => "<!-- shaka:reply:post-implementation-#{head[0, 7]}-abc12345 -->\nReport\n\n" \
                "#{Shaka::PostImplementationEvidence.attestation(head, state)}" }
  end

  def check(comments:, **)
    github = FakeGitHub.new(pull: pull_data(**), comments:)
    [Shaka::FinishCheck.new(github, exempt: EXEMPT).call(publish: true, target_url: 'https://run'), github]
  end
end
