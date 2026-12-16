# frozen_string_literal: true

require_relative 'test_helper'
require 'shaka/handoff'
require 'shaka/merge_required_labels'
require 'shaka/publication/publication'
require 'shaka/publication/publishing'
require 'shaka/usage/journal'

# Answers the reads handoff makes, so each test states only the PR state it cares about.
class HandoffFakeGitHub
  LABELS = 'repos/owner/repo/issues/42/labels'
  REVIEWS = 'repos/owner/repo/pulls/42/reviews'
  COMMENTS = 'repos/owner/repo/issues/42/comments'
  # The agent's own account can write, so its usage snapshots count without a test naming it.
  AGENT_PERMISSION = 'repos/owner/repo/collaborators/shaka-agent/permission'
  AGENT_WRITER = { 'user' => { 'login' => 'shaka-agent' }, 'permission' => 'write' }.freeze
  TRUST_FILE = '.agents/shaka/trusted-github-actors.yml'

  attr_reader :repository, :number

  def initialize(pull)
    @repository = 'owner/repo'
    @number = 42
    @pull = pull
  end

  def snapshot
    labels = Array(@pull[:labels]).map { |name| { 'name' => name } }
    data = { 'state' => @pull[:state], 'headRefOid' => @pull[:head], 'number' => 42,
             'isDraft' => @pull.fetch(:draft, false), 'author' => { 'login' => @pull.fetch(:author, 'shaka-agent') },
             'isMergeQueueEnabled' => @pull[:queue], 'labels' => { 'totalCount' => labels.length, 'nodes' => labels } }
    data.merge(@pull.fetch(:snapshot_details, {}))
  end

  def required_checks = @pull[:checks]
  def configured_required_checks = []
  def viewer_login = @pull.fetch(:viewer, 'shaka-agent')
  def issue_comments = @pull[:comments]

  # The batched writer lookup passes its variables as a positional hash; it always fails here.
  def graphql(query, batch = nil, **variables)
    batch_failure(batch) if batch
    return { 'repository' => @pull.fetch(:queue_settings) } if query.include?('squashMergeCommitMessage')
    return closing_references if query.include?('closingIssuesReferences')

    return trust_settings(query, variables[:expression]) if trust_query?(query)
    raise Shaka::Error, 'GraphQL failed or returned missing data.' if @pull[:threads] == :unreadable

    page = { 'nodes' => @pull.fetch(:threads, []), 'pageInfo' => { 'hasNextPage' => false } }
    { 'repository' => { 'pullRequest' => { 'reviewThreads' => page } } }
  end

  def closing_references
    nodes = @pull.fetch(:closes, []).map do |number|
      { 'number' => number, 'repository' => { 'nameWithOwner' => @repository } }
    end
    references = { 'totalCount' => nodes.size, 'nodes' => nodes }
    { 'repository' => { 'pullRequest' => { 'closingIssuesReferences' => references } } }
  end

  def api(path, **)
    return { 'login' => 'shaka-agent' } if path == 'user'
    return AGENT_WRITER if path == AGENT_PERMISSION
    return visibility if path == 'repos/owner/repo'
    return team_membership(Regexp.last_match(1)) if path =~ %r{\Aorgs/owner/teams/core/memberships/([^/]+)\z}
    return permission(Regexp.last_match(1)) if path =~ %r{\Arepos/owner/repo/collaborators/([^/]+)/permission\z}
    raise "unexpected read #{path}" unless path == 'repos/owner/repo/pulls/42'

    { 'body' => @pull[:body], 'head' => { 'sha' => @pull.fetch(:final_head, @pull[:head]) } }
  end

  def batch_failure(batch)
    @pull[:batch_reads]&.push(batch.size)
    raise Shaka::Error, 'collaborator batch failed'
  end

  def trust_query?(query) = @pull[:allowlist] && query.match?(/defaultBranchRef|object\(/)

  # The default branch's trusted-actor file, when a test supplies :allowlist. Only the copy at the
  # default branch's commit exists, so reading any other revision fails.
  def trust_settings(query, expression)
    base = { 'repository' => { 'defaultBranchRef' => { 'target' => { 'oid' => 'b' * 40 } } } }
    return base unless query.include?('object(')
    raise Shaka::Error, "no trust file at #{expression}" unless expression == "#{'b' * 40}:#{TRUST_FILE}"

    text = @pull.fetch(:allowlist)
    { 'repository' => { 'object' => { '__typename' => 'Blob', 'isBinary' => false, 'isTruncated' => false,
                                      'byteSize' => text.bytesize, 'text' => text } } }
  end

  def team_membership(login)
    raise Shaka::Error, 'not a member' unless @pull.fetch(:team_members, []).include?(login)

    { 'state' => 'active', 'url' => "https://api.github.com/orgs/owner/teams/core/memberships/#{login}" }
  end

  # A repository is private unless a test says otherwise, so no author is screened.
  def visibility
    raise Shaka::Error, 'Repository visibility is unavailable.' if @pull[:visibility] == :unreadable

    { 'visibility' => @pull.fetch(:visibility, 'private') }
  end

  # Logins in :writers have write access; one in :unverifiable fails every permission read, and one
  # in :fail_once fails only its first.
  def permission(login)
    @pull[:permission_reads]&.push(login)
    raise Shaka::Error, 'permission read failed' if @pull.fetch(:unverifiable, []).include?(login)
    raise Shaka::Error, 'permission read failed' if @pull[:fail_once]&.delete(login)

    { 'user' => { 'login' => login }, 'permission' => @pull.fetch(:writers, []).include?(login) ? 'write' : 'read' }
  end

  def api_list(path)
    return @pull[:labels].map { |name| { 'name' => name } } if path.start_with?(HandoffFakeGitHub::LABELS)
    return @pull[:reviews] if path.start_with?(HandoffFakeGitHub::REVIEWS)
    return Array(@pull[:comments]) + usage if path.start_with?(HandoffFakeGitHub::COMMENTS)

    raise "unexpected list #{path}"
  end

  # A PR whose head already has a usage snapshot, unless a test names other snapshots.
  def usage = @pull.fetch(:usage) { [HandoffFixtures.usage_snapshot(@pull[:head])] }
end

# Renders the PR text handoff reads, so parsing is tested against what the helper publishes.
module HandoffFixtures
  HEAD = 'a' * 40
  OLD = 'c' * 40
  WIP = { 'owner' => 'm5 · Claude Code · k7q2', 'task' => 'shaka #256 handoff', 'thread' => 'UNKNOWN',
          'last_observed_activity' => '2026-09-25 13:31 HST', 'revision' => "feature @ #{HEAD}",
          'workspace' => 'UNKNOWN', 'unfinished_work' => 'none', 'stopped_because' => 'paused',
          'merge_authority' => 'ask', 'state' => 'awaiting hosted checks', 'next_action' => 'rerun handoff' }.freeze

  IDENTITY = { 'agent' => 'Claude Code', 'provider' => 'Anthropic', 'model' => 'claude-opus-5-5',
               'effort' => 'medium' }.freeze
  PROVENANCE = { 'task_source' => 'issue', 'initial_prompt' => 'EXCLUDED',
                 'task_url_omission_reason' => 'Task URL not recorded in fixture.',
                 'requested_model' => 'UNKNOWN', 'requested_effort' => 'UNKNOWN',
                 'recommended_model' => 'UNKNOWN', 'recommended_effort' => 'UNKNOWN',
                 'active_model' => 'UNKNOWN', 'active_effort' => 'UNKNOWN' }.freeze
  TABLE = { 'columns' => %w[Check Result], 'rows' => [%w[validate pass]] }.freeze
  USAGE_COLUMN = {
    'label' => 'anthropic', 'provider' => 'anthropic', 'model' => 'claude-opus-5-5', 'routed' => 'UNKNOWN',
    'effort' => 'medium', 'credits' => 'UNKNOWN', 'usd' => 'UNKNOWN', 'input' => '1',
    'cached_input' => '0', 'output' => '0', 'reasoning_output' => 'UNKNOWN', 'cache_writes' => 'UNKNOWN'
  }.freeze
  USAGE = { 'note' => 'Native usage is PARTIAL.',
            'records' => [USAGE_RECORD.merge('columns' => [USAGE_COLUMN])] }.freeze

  def self.rendered(wip = WIP, extra = {})
    Shaka::Publication.description(
      { 'identity' => IDENTITY, 'summary' => 'A summary.', 'table' => TABLE, 'deployment' => 'none',
        'steps_besides_merging' => 'none',
        'intent' => INTENT, 'verification' => VERIFICATION,
        'provenance' => PROVENANCE, 'usage' => USAGE, 'details' => [], 'wip' => wip }.merge(extra)
    )
  end

  # The body as `description` stores it: the rendered text inside the helper's markers.
  def self.walkthrough(head, author: 'shaka-agent', commit: head)
    body = Shaka::Publication.walkthrough('identity' => IDENTITY, 'summary' => 'What changed.', 'head' => head)
    { 'id' => 7, 'state' => 'COMMENTED', 'body' => body, 'submitted_at' => '2026-09-25T00:00:00Z',
      'user' => { 'login' => author }, 'commit_id' => commit }
  end

  STATES = { 'pass' => 'SUCCESS', 'pending' => 'PENDING', 'skipping' => 'SKIPPED' }.freeze

  AGENT_POST = "🤖 Claude Code · Anthropic · claude-opus-5-5 · medium\n\nDone."
  PERSON_POST = 'Please rename this.'

  # A review thread opened by opener, with later comments from each login in replies. A login
  # ending in [bot] is a Bot author, which GraphQL names without the suffix. A shaka-agent login
  # posts as the agent unless given as [login, body].
  def self.thread(id, resolved: false, replies: [], opener: 'reviewer')
    comments = [opener, *replies].each_with_index.map do |login, index|
      login, body = login.is_a?(Array) ? login : [login, post(login)]
      author = { '__typename' => login.end_with?('[bot]') ? 'Bot' : 'User', 'login' => login.delete_suffix('[bot]') }
      { 'fullDatabaseId' => "#{id.delete('^0-9')}#{index + 1}", 'author' => author, 'body' => body }
    end
    page = { 'nodes' => comments, 'pageInfo' => { 'hasNextPage' => false } }
    { 'id' => id, 'isResolved' => resolved, 'comments' => page }
  end

  def self.post(login) = login.start_with?('shaka-agent') ? AGENT_POST : PERSON_POST

  # A conversation comment as REST lists it.
  def self.comment(id, body = PERSON_POST, author: 'shaka-agent')
    { 'id' => id, 'user' => { 'login' => author }, 'body' => body,
      'html_url' => "https://github.com/owner/repo/pull/42#issuecomment-#{id}" }
  end

  # A usage-journal comment, as `usage publish` appends it, naming the given commits.
  def self.usage_snapshot(*commits, author: 'shaka-agent', id: 900, response: "r-#{id}", input: '1')
    column = USAGE_COLUMN.merge('label' => 'implementation', 'input' => input)
    record = USAGE_RECORD.merge('host' => 'codex', 'responses' => [response].compact, 'commits' => commits,
                                'note' => 'Native sample.', 'columns' => [column])
    body = Shaka::UsageJournal.new(nil, identity: AGENT_POST.lines.first.chomp).send(:body, [record], 'handoff')
    comment(id, body, author:)
  end

  def self.check(bucket) = { 'name' => 'validate', 'state' => STATES.fetch(bucket), 'bucket' => bucket }

  def self.description(wip = WIP, extra = {})
    "#{Shaka::Publishing::OPEN_MARK}\n#{rendered(wip, extra)}#{Shaka::Publishing::CLOSE_MARK}"
  end
end

# Runs handoff against a fake PR whose defaults owe nothing, so each test changes one fact.
module HandoffHarness
  include HandoffFixtures

  def walkthrough(...) = HandoffFixtures.walkthrough(...)
  def check(bucket) = HandoffFixtures.check(bucket)
  def thread(...) = HandoffFixtures.thread(...)
  def comment(...) = HandoffFixtures.comment(...)

  def description(wip = WIP, extra = {}) = HandoffFixtures.description(wip, extra)

  # pull[:trusted] lists the users the trusted-actor settings name; pull[:trust_from_github] skips
  # that and loads them as production does.
  # Loading from GitHub reads no machine allowlist, so the test sees only the default branch's file.
  def screen(github, trust_config, from_github)
    return Shaka::Handoff::ThreadScreen.new(github, trust_config:) unless from_github

    Shaka::Handoff::ThreadScreen.new(github, machine_path: File.join(__dir__, 'missing', 'trusted.yml'))
  end

  def handoff(expected: HEAD, woken_by: nil, post_implementation: nil, walkthrough_publish: nil, **pull)
    defaults = { state: 'OPEN', head: HEAD, labels: ['awaiting-resume'], body: description,
                 reviews: [walkthrough(HEAD)], checks: [check('pass')], comments: [] }
    github = HandoffFakeGitHub.new(defaults.merge(pull))
    trust_config = { users: pull.fetch(:trusted, []), bots: pull.fetch(:bots, []), metadata_bots: [],
                     teams: pull.fetch(:teams, []) }
    Shaka::Handoff.new(github, post_implementation:, walkthrough_publish:)
                  .tap { |item| configure_handoff(item, github, trust_config, pull) }
                  .call(head: expected, woken_by:)
  end

  def configure_handoff(item, github, trust_config, pull)
    item.thread_screen = screen(github, trust_config, pull[:trust_from_github])
    item.required_labels = Shaka::MergeRequiredLabels.new(github, pull[:required_labels]) if pull[:required_labels]
    item.qa_expected = pull[:qa_expected]
  end
end
