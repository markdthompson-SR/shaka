# frozen_string_literal: true

require_relative 'base_checks'
require_relative 'error'
require_relative 'graphql_refusal'
require_relative 'required_checks'

module Shaka
  # Reads one PR head together with the required checks observed for it.
  class Status
    APPROVAL_HOLD = 'approval hold'
    # GitHub's state for a run held at a deployment-environment approval. It stays there until a person
    # approves it, so it is marked blocked rather than left looking like a check that will finish.
    WAITING = 'WAITING'

    # rest_fallback reads over REST when GitHub refuses GraphQL; `shaka pr` and the merge-approval label
    # ask for it. base_checks adds BaseChecks's report, which only `shaka pr` asks for.
    # include_body retains the PR body for internal readiness checks and omits untrusted prose from `shaka pr`.
    def initialize(github, seam_required_checks: nil, rest_fallback: false, base_checks: false, include_body: false)
      @github = github
      @seam_required_checks = seam_required_checks
      @rest_fallback = rest_fallback
      @base_checks = base_checks
      @include_body = include_body
    end

    def call
      read(@github)
    rescue GraphqlRefused
      raise unless @rest_fallback

      read(@github.over_rest)
    end

    private

    # Every head read sits between the two snapshots, so a head that moves meanwhile is refused
    # rather than paired with another commit's checks. The base names the branch whose rules
    # the check list uses, so a retarget meanwhile is refused too.
    def read(reader)
      first = reader.snapshot
      checks = required_checks(reader)
      compared = base_checks(reader, first['baseRefName'], checks) if @base_checks
      current = reader.snapshot
      raise Error, 'PR head changed while reading status; retry.' unless current['headRefOid'] == first['headRefOid']
      raise Error, 'PR base changed while reading status; retry.' if current['baseRefName'] != first['baseRefName']

      result = current.merge(checks, compared || {})
      @include_body ? result : result.except('body')
    end

    # Like required checks, an unreadable base comparison is reported rather than failing the read.
    # `required` also marks the checks merge.required_checks names, as MergeBaseFailures does.
    def base_checks(reader, base_ref, checks)
      required = checks['requiredChecks']&.map { |check| check['name'] }&.union(Array(@seam_required_checks))
      BaseChecks.new(@github).call(base_ref, reader.checks, required)
    rescue Error => e
      { 'baseChecksUnavailable' => e.message }
    end

    # A repository without required checks is a valid state for reading, not a failure.
    def required_checks(reader)
      gate = RequiredChecks.new(reader, seam_names: @seam_required_checks).call
      { 'requiredChecks' => gate.fetch('checks').map { |check| mark_hold(check) },
        'requiredChecksSource' => gate.fetch('source') }
    rescue Error => e
      { 'requiredChecks' => nil, 'requiredChecksUnavailable' => e.message }
    end

    def mark_hold(check)
      held = check.is_a?(Hash) && check['state'] == WAITING
      held ? check.merge('blocked' => APPROVAL_HOLD) : check
    end
  end
end
