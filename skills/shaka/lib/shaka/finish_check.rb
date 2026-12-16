# frozen_string_literal: true

require 'uri'
require_relative 'error'
require_relative 'github'
require_relative 'configuration/trust_config'
require_relative 'post_implementation/evidence'
require_relative 'publication/managed_region'
require_relative 'finish_check/verdict'
require_relative 'finish_check/status_writer'

module Shaka
  # Sets the shaka/evidence commit status that a repository can require before any merge, including a click on
  # GitHub's merge button. It reads only GitHub API data: the PR, its comments, and the default branch's trusted
  # actors. It proves a checkpoint and description exist for the head, not that the checkpoint was careful.
  class FinishCheck
    CONTEXT = 'shaka/evidence'
    # GitHub rejects a longer commit status description.
    DESCRIPTION_LIMIT = 140
    # A whole skip line; Verdict#skip_reason also requires a letter or digit in the reason. A hyphen or en
    # dash stands in for the em dash people rarely type.
    OVERRIDE = /^Shaka: skip [—–-] *([[:graph:]][^\n]*?)[ \t]*$/

    # `same_repository` holds only when the branch is in this repository and, once evaluated, its author can
    # write here now.
    Pull = Data.define(:url, :author, :head, :same_repository, :open, :body)

    extend Verdict
    include StatusWriter

    # `exempt` lists PR authors that pass without a finish; the workflow template names them.
    def initialize(github, exempt: [])
      @github = github
      @exempt = exempt
    end

    # Writes this PR's result on its newest commit. GitHub keeps one status per commit, so when two open PRs
    # share that commit, the PR whose run finishes last sets it; the guide says so.
    # `head` is the commit the triggering event names, when it names one, so a failed PR read can still
    # replace an earlier success on that commit with an error.
    def call(publish: false, target_url: nil, head: nil)
      pull = read_pull(head, publish, target_url)
      base = { 'head' => pull.head, 'context' => CONTEXT }
      return base.merge('basis' => 'closed', 'published' => false) unless pull.open

      result = evaluate(pull)
      write(pull.head, result, target_url) if publish
      result.merge(base).merge('published' => publish == true)
    end

    private

    # Reads the comments once and judges the newest checkpoint from anyone who could count. The author's
    # permission is read only when it can change the result: their own checkpoint is the newest, or a skip
    # line would pass a PR that its checkpoints fail. An exemption needs no read at all.
    def evaluate(pull)
      outside = pull.with(same_repository: false)
      self.class.without_finish(outside, @exempt) || skip_or(pull, checkpoint_result(pull, outside))
    rescue Error => e
      failed(e)
    end

    # A skip line from a writer still passes when checkpoints cannot be read.
    def checkpoint_result(pull, outside)
      checkpointed(pull, outside)
    rescue Error => e
      failed(e)
    end

    # A writer's skip line wins so the status repeats its reason. When checkpoints already pass, a failed
    # permission lookup keeps that success instead of blocking the PR.
    def skip_or(pull, result)
      return result unless pull.same_repository && self.class.skip_reason(pull.body)

      writer?(pull.author) ? self.class.without_finish(pull, []) : result
    rescue Error
      raise unless result['state'] == 'success'

      result
    end

    def checkpointed(pull, outside)
      listed = listed_users
      snapshot = Snapshot.new(@github.issue_comments)
      newest, by_listed = [listed | [pull.author.downcase], listed].map { attested(snapshot, it) }
      newest == by_listed ? self.class.finished(outside, newest) : author_checkpoint(pull, newest, by_listed)
    end

    # The newest checkpoint is the author's own, which counts only while they can write here. When a listed
    # user's checkpoint and the author's both pass, the answer is the same either way, so no lookup runs.
    def author_checkpoint(pull, newest, by_listed)
      listed = self.class.finished(pull.with(same_repository: false), by_listed)
      own = self.class.finished(pull, newest)
      return listed if [own, listed].all? { it['state'] == 'success' }

      pull.same_repository && writer?(pull.author) ? own : listed
    end

    # The PR's comments as read once, so every choice below sees the same list.
    Snapshot = Struct.new(:issue_comments)

    # A failed read must not leave an earlier success standing on this head.
    def failed(error)
      { 'state' => 'error', 'description' => "Could not check: #{error.message}"[0, DESCRIPTION_LIMIT],
        'basis' => 'error' }
    end

    def read_pull(event_head, publish, target_url)
      pull
    rescue Error => e
      begin
        write(event_head, failed(e), target_url) if publish && event_head
      rescue Error
        nil # The PR read's error explains the run; a refused status write would hide it.
      end
      raise e
    end

    def pull
      data = @github.api("repos/#{@github.repository}/pulls/#{@github.number}")
      head = data.dig('head', 'sha').to_s
      raise Error, 'PR head is unavailable.' unless head.match?(/\A[0-9a-f]{40}\z/)

      author = data.dig('user', 'login').to_s
      Pull.new(url: data['html_url'].to_s, author:, head:, open: data['state'] == 'open', body: body(data),
               same_repository: same_repository?(data))
    end

    # GitHub's web editor saves CRLF; the description markers are matched on LF.
    def body(data) = data['body'].to_s.gsub("\r\n", "\n")

    def same_repository?(data) = data.dig('head', 'repo', 'full_name') == data.dig('base', 'repo', 'full_name')

    # A branch in this repository does not prove its PR's author can write here: anyone who can read the
    # repository can open a PR from an existing branch, and access can be revoked later. GitHub answers `none`
    # for an app's bot account; a failed lookup becomes an error status rather than a guess.
    def writer?(login)
      return false if login.empty?
      return @writer if defined?(@writer)

      path = "repos/#{@github.repository}/collaborators/#{URI.encode_www_form_component(login)}/permission"
      @writer = %w[admin maintain write].include?(@github.api(path)['permission'])
    end

    # Checkpoints count from the default branch's trusted users, and from the author of a same-repository
    # branch, who already has write access. A fork's author can comment but not push, so theirs does not count.
    def listed_users
      trust = PublicComments::TrustConfig.new(@github, machine_path: nil)
      trust.load(base_oid: trust.default_base_oid)[:users].to_a
    end

    def attested(comments, accounts) = PostImplementationEvidence.new(comments, accounts:).attested
  end
end
