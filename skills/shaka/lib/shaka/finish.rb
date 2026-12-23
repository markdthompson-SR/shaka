# frozen_string_literal: true

require_relative 'error'
require_relative 'labels'
require_relative 'handoff/wip_note'
require_relative 'publication/managed_region'
require_relative 'publication/merge_warning_region'
require_relative 'publication/verification_line'

module Shaka
  # Plans a finish: Shaka's description region and checkpoint on an open PR written without Shaka,
  # in place. It reads the live PR and decides which steps are due and whether fix commits may go on the PR's
  # own branch; it writes nothing.
  class Finish
    # The shaka/evidence status passes only after a finish publishes, and each publication reruns it, so the
    # hosted checks a finish reports and rereads leave it out: it is neither a failure to fix nor a change.
    EVIDENCE_CONTEXT = 'shaka/evidence'

    LABEL = Labels::FINISH
    # A finish starts from another harness, so these stay unavailable instead of guessed.
    UNAVAILABLE = ['original request', 'task timing', "author's model, effort, and usage"].freeze
    # The author names the branch, and it reaches Git's config keys and command lines, so only a plain name passes.
    BRANCH = %r{\A[A-Za-z0-9_][A-Za-z0-9._/-]*\z}
    # A push URL naming a github.com repository over HTTPS, with or without user info, or SSH.
    REMOTE = %r{\A(?:https://(?:[^@/\s]+@)?github\.com/|git@github\.com:|ssh://git@github\.com(?::22)?/)
                ([A-Za-z0-9-]+/[A-Za-z0-9._-]+?)(?:\.git)?/?\z}xi

    # True when a push URL names the repository; GitHub compares owner and name without case.
    def self.names_repository?(url, repository)
      named = url.to_s[REMOTE, 1]
      !named.nil? && named.casecmp?(repository)
    end

    # `checks` are the head's check runs and commit statuses as `Reads#head_facts` rows. A reread during
    # publication accepts a draft, since a blocked checkpoint makes one; the first read and the read just before
    # a ready checkpoint do not.
    # `options` are the prompt's requests, `review` and `screenshots`, and `reread`.
    # `settings_change` is true when the PR changes Shaka's settings, which only setup or migration publication carries.
    # `default_branch` is the repository's, which a fix never goes to.
    def initialize(pull, checks: [], settings_change: false, default_branch: nil, **options)
      @pull = pull
      @default_branch = default_branch
      @settings_change = settings_change == true
      @checks = checks
      @review, @screenshots, @reread = options.values_at(:review, :screenshots, :reread).map { |value| value == true }
    end

    def plan
      refuse!
      { 'pull' => @pull['number'], 'url' => @pull['url'], 'head' => @pull['headRefOid'],
        'base' => @pull['baseRefName'], 'base_head' => @pull['baseRefOid'], **state,
        'steps' => steps, 'skipped' => skipped, 'hosted_checks' => hosted_checks, 'fixes' => fixes,
        'merge' => 'never', 'unavailable' => UNAVAILABLE,
        'linked_issues' => Array(@pull['closingIssuesReferences']).map { |issue| issue.slice('number', 'url') } }
    end

    private

    # A retained Shaka warning holds any ready publication until a maintainer clears it.
    def state
      { 'draft' => @pull['isDraft'] == true, 'merge_warning' => leading_warning?(normalized_body),
        'requested_by_label' => labelled? }
    end

    # Counted for the head the plan names; a finish publishes once nothing is pending. `states` lets a reread
    # notice a check that changed outcome, or which same-named run failed, without changing the counts. It leaves
    # out runs of the evidence workflow, which this finish's own description edits start, unless one failed.
    def hosted_checks
      compared = hosted.reject { it['evidence_run'] && it['bucket'] != 'fail' }
      states = compared.map { |row| row.values_at('name', 'bucket', 'link') }
      { 'head' => @pull['headRefOid'], 'total' => hosted.size, 'counts' => hosted.map { it['bucket'] }.tally,
        'failed' => checks_in('fail'), 'pending' => checks_in('pending'), 'states' => states.sort }
    end

    def hosted = @checks.reject { it['name'] == EVIDENCE_CONTEXT }

    def checks_in(bucket) = hosted.select { |row| row['bucket'] == bucket }.map { |row| row.slice('name', 'link') }

    # A finish adds to a PR a person can still merge; a PR a Shaka task owns already has its owner.
    def refuse!
      reason = refusal
      raise Error, "#{@pull['url']} #{reason}" if reason
    end

    def normalized_body = @pull['body'].to_s.gsub("\r\n", "\n")

    def refusal
      body = normalized_body
      return "is #{@pull['state'].to_s.downcase}; a polish needs an open PR." unless @pull['state'] == 'OPEN'
      return 'has WIP Details, so a Shaka task owns it; resume that task or take it over.' if
        Handoff::WipNote.extract(body)
      return "changes Shaka's settings, which a polish cannot describe; use the full workflow." if @settings_change
      return "quotes Shaka's markers in the author's text; ask the author to remove them first." if
        foreign_markers?(body)

      # Nothing in the body proves who made a draft, so every draft waits for a person to mark it ready.
      'is a draft, and a ready checkpoint would mark it ready; ask its author to mark it ready first.' if
        @pull['isDraft'] && !@reread
    end

    # Publication replaces whatever sits between Shaka's markers and refuses a body whose markers do not pair.
    # A description region must be one Shaka wrote, and a merge warning is Shaka's only as the one pair that opens
    # a body holding such a region, where publication puts it.
    def foreign_markers?(body)
      warned = marked?(body, MergeWarningRegion::OPEN, MergeWarningRegion::CLOSE)
      return false unless warned || marked?(body, Publishing::OPEN_MARK, Publishing::CLOSE_MARK)
      return true unless Publishing.managed_region(body)&.include?(VerificationLine::MARKER)

      warned && !leading_warning?(body)
    end

    def marked?(body, *marks) = marks.any? { |mark| body.include?(mark) }

    def leading_warning?(body)
      body.start_with?(MergeWarningRegion::OPEN) &&
        [MergeWarningRegion::OPEN, MergeWarningRegion::CLOSE].all? { |mark| body.scan(mark).one? }
    end

    def labelled? = Array(@pull['labels']).any? { |label| label['name'] == LABEL }

    # In order. The description comes before the checkpoint because the checkpoint reads its content.
    def steps
      ['recover_task', ('review' if @review), ('screenshots' if @screenshots), 'description', 'checkpoint',
       'hand_back'].compact
    end

    def skipped
      { 'local_validation' => 'A polish reads hosted check results instead.',
        'review' => ('Not requested; ask for a polish "with review" to add it.' unless @review),
        'screenshots' => ('Not requested; ask for a polish "with screenshots" to add it.' unless @screenshots) }
        .compact
    end

    # Fix commits go on top of the PR's own branch, never to a new branch or PR, and never rewrite it. A fork's
    # code is never run locally, and committing in its checkout would run its hooks, so a fork gets a report.
    def fixes
      owner = @pull.dig('headRepositoryOwner', 'login')
      name = @pull.dig('headRepository', 'name')
      reason = fixes_refusal(owner, name)
      return { 'push' => false, 'reason' => "#{reason} Describe each fix for the author instead." } if reason

      { 'push' => true, 'repository' => "#{owner}/#{name}", 'branch' => @pull['headRefName'] }
    end

    def fixes_refusal(owner, name)
      branch = @pull['headRefName'].to_s
      return 'The head repository is gone.' unless owner && name
      return 'The PR comes from a fork, whose code a polish does not run.' if @pull['isCrossRepository'] != false
      return 'The branch name has characters Shaka will not pass to Git.' unless plain?(branch)

      return 'The default branch is unknown, so the PR branch might be it.' if @default_branch.to_s.empty?

      "The PR's branch is the default branch, which a polish never pushes to." if branch == @default_branch
    end

    def plain?(branch) = branch.match?(BRANCH) && !branch.include?('..') && !branch.end_with?('.lock', '/')
  end
end
