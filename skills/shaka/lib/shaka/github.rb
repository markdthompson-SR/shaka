# frozen_string_literal: true

require 'json'
require 'open3'
require_relative 'call_log'
require_relative 'error'
require_relative 'graphql_refusal'
require_relative 'publication/publishing'
require_relative 'prose_limits'
require_relative 'review_thread'
require_relative 'walkthrough/evidence'
require_relative 'walkthrough/history'
require_relative 'github/check_list'
require_relative 'github/included_response'
require_relative 'github/required_check_rules'
require_relative 'github/rest_reads'
require_relative 'github/review_evidence_reads'
require_relative 'github/squash_comment'
require_relative 'github/start_comment'
require_relative 'github/timings_comment'
require_relative 'github/walkthrough_notes'
require_relative 'github/walkthrough_pending'

module Shaka
  # The native pull-request evidence a publication decision depends on.
  SNAPSHOT_QUERY = <<~GRAPHQL
    query($owner: String!, $name: String!, $number: Int!) {
      repository(owner: $owner, name: $name) {
        pullRequest(number: $number) {
          id number url state isDraft body author { login } headRefOid headRefName baseRefName merged mergeCommit { oid }
          mergeStateStatus reviewDecision viewerCanMergeAsAdmin
          changedFiles additions deletions commits { totalCount }
          isInMergeQueue isMergeQueueEnabled autoMergeRequest { enabledAt }
          mergeQueueEntry {
            id position state estimatedTimeToMerge
            headCommit { oid }
            baseCommit { oid }
          }
          headRepository { nameWithOwner } baseRepository { nameWithOwner }
          labels(first: 100) { totalCount nodes { name } }
        }
      }
    }
  GRAPHQL
  MERGE_QUEUE_FEATURE = 'merge_queue'

  # Adds feature-aware GraphQL requests while preserving keyword-variable callers.
  module GraphqlTransport
    def graphql(query, variables = {}, feature: nil, **keyword_variables)
      variables = keyword_variables unless keyword_variables.empty?
      headers = feature ? ["GraphQL-Features: #{feature}"] : []
      response = api('graphql', method: 'POST', fields: { query: query, variables: variables }, headers: headers)
      raise Error, 'GraphQL failed or returned missing data.' if response['errors'] || !response['data'].is_a?(Hash)

      response['data']
    end
  end

  # Reads native PR evidence and publishes reviews bound to its current commit.
  class GitHub
    include Publishing
    include GraphqlTransport
    include CheckList
    include RequiredCheckRules
    include RestReads
    include ReviewEvidenceReads
    include SquashComment
    include TimingsComment
    include WalkthroughNotePosting
    include WalkthroughPending

    attr_reader :repository, :number

    def initialize(repository, number, runner: nil)
      unless repository.is_a?(String) && repository.ascii_only? &&
             repository.match?(%r{\A[\w-]+/(?!\.{1,2}\z)[\w.-]+\z})
        raise Error, 'Expected a GitHub repository in OWNER/REPO form.'
      end

      @repository = repository
      @number = positive_integer(number).tap { CallLog.first_tag(repository:, number: it) }
      @runner = runner || ->(argv, stdin_data:) { Open3.capture3(*argv, stdin_data: stdin_data) }
    end

    def snapshot
      owner, name = @repository.split('/')
      repository = graphql(SNAPSHOT_QUERY, { owner: owner, name: name, number: @number },
                           feature: MERGE_QUEUE_FEATURE)['repository']
      result = repository['pullRequest'] if repository.is_a?(Hash)
      raise Error, 'GitHub did not return the requested pull request.' unless result.is_a?(Hash)

      result
    end

    def review(id) = api("#{reviews_path}/#{positive_integer(id)}")

    def resolve_thread(thread_id)
      ReviewThread.resolve(self, thread_id)
    end

    # notes are the review's inline comments, as Walkthrough::Notes resolves and checks them.
    def walkthrough(head:, body:, notes: [], seam_required_checks: nil, prose: ProseLimits.new)
      body = publishable(body)
      WalkthroughText.verify_recognizable!(body, head)
      pull = verify_head(head, rest: true)
      @walkthrough_base = pull['baseRefName']
      WalkthroughEvidence.new(self, seam_required_checks:, pull:).verify(head, body)
      published = record_walkthrough(head, body, notes) do |html|
        prose.verify!(html, kind: :walkthrough, changed_lines: ProseLimits.changed_lines(pull))
      end
      published.merge('earlier_walkthroughs' => WalkthroughHistory.new(self).collapse(published))
    end

    def api(path, method: 'GET', fields: {}, expected: Hash, headers: [])
      argv = ['gh', 'api', path]
      headers.each { |header| argv.push('-H', header) }
      argv.push('--method', method, '--input', '-', *IncludedResponse.flags(method, path))
      result = execute(argv, input: JSON.generate(fields))
      raise Error, 'GitHub API response has an unexpected type.' unless result.is_a?(expected)

      result
    end

    def api_list(path) = api(path, expected: Array)

    private

    def positive_integer(value)
      unless value.to_s.ascii_only? && value.to_s.match?(/\A[1-9]\d*\z/)
        raise Error, 'Expected a positive integer identifier.'
      end

      value.to_i
    end

    def reviews_path = "repos/#{@repository}/pulls/#{@number}/reviews"

    # Notes count toward the prose limits, so they cannot carry what the body may not.
    def record_walkthrough(head, body, notes, &)
      created, rendering = created_walkthrough(head, body, notes, &)
      published = review(created['id'])
      verify_review(published, created['id'], head, body)
      verify_notes(created['id'], notes)
      verify_head(head, review_id: created['id'], rest: true)
      rendering ? published.merge('rendering' => rendering) : published
    end

    # Only a walkthrough opts in to `rest`, which reads the head over REST where GitHub refuses GraphQL.
    def verify_head(head, review_id: nil, rest: false)
      raise Error, 'Expected a full commit SHA.' unless head.is_a?(String) && head.match?(/\A[0-9a-f]{40}\z/)

      pr = rest ? state_snapshot : snapshot
      return pr if pr['state'] == 'OPEN' && pr['headRefOid'] == head

      detail = review_id ? " Review #{review_id} was created; inspect the PR before retrying." : ''
      raise Error, "Pull request is not open at the expected head.#{detail}"
    end

    def verify_review(review, id, head, body)
      return if review.values_at('id', 'state', 'commit_id', 'body') == [id, 'COMMENTED', head, body]

      raise Error, 'Published walkthrough review did not match its commit, body, or COMMENT state.'
    end

    def execute(argv, input: '', accepted: [0]) = parse_json(IncludedResponse.body(capture(argv, input:, accepted:)))

    def capture(argv, input: '', accepted: [0])
      stdout, stderr, status = @runner.call(argv, stdin_data: input)
      unless accepted.include?(status.exitstatus)
        raise GraphqlRefused.for_gh(argv, IncludedResponse.failure(argv, status.exitstatus, stdout), stderr)
      end

      utf8(stdout)
    rescue Errno::ENOENT
      raise Error, 'GitHub CLI is unavailable; install gh and authenticate.'
    end

    def parse_json(output)
      JSON.parse(utf8(output))
    rescue JSON::ParserError
      raise Error, 'GitHub returned invalid JSON.'
    end

    def utf8(value)
      raise Error, 'Expected UTF-8 text.' unless value.is_a?(String)

      text = value.dup.force_encoding(Encoding::UTF_8)
      raise Error, 'Invalid UTF-8 text.' unless text.valid_encoding?

      text
    end
  end
end
