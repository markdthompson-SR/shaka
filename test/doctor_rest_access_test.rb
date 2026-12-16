# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'doctor_helper'

# Claude Code cloud sessions refuse GitHub GraphQL but allow REST, so doctor reads
# repository access over REST there, still never passes access it did not see, and
# reports the refusal that stops the commands needing GraphQL.
class DoctorRestAccessTest < Minitest::Test
  include DoctorHelper

  # The first line `gh repo view` printed in a Claude Code cloud session, trimmed before the proxy's route list.
  BLOCKED = ['', 'HTTP 403: GitHub GraphQL is not available from Claude Code sessions; use the REST API ' \
                 "(gh api repos/{owner}/{repo}/...). (https://api.github.com/graphql)\n", false].freeze
  REST = %w[gh api --hostname github.com].freeze
  # How `gh repo view` answers for an installation token: no permission at all.
  UNSTATED = '{"nameWithOwner":"owner/repo","url":"https://github.com/owner/repo","viewerPermission":""}'
  INSTALLED = ['{"total_count":1}', '', true].freeze

  def test_a_blocked_graphql_reads_write_access_over_rest_and_reports_the_refusal
    in_checkout do |root|
      calls = []
      report, = doctor(root:, runner: rest_runner(calls, permissions: { 'admin' => false, 'push' => true }))
      assert_includes line(report, 'Repository access'), '[HEALTHY]'
      assert_includes line(report, 'Repository access'), 'owner/repo is writable as WRITE (read over REST)'
      assert_includes line(report, 'GitHub GraphQL'),
                      '[FAILED] GitHub GraphQL — GitHub refused GraphQL here: HTTP 403: GitHub GraphQL is not ' \
                      "available from Claude Code sessions\n"
      assert_includes calls, [*REST, 'repos/{owner}/{repo}']
    end
  end

  def test_a_blocked_graphql_with_read_only_rest_access_fails_the_access_check
    in_checkout do |root|
      report, = doctor(root:, runner: rest_runner([], permissions: { 'push' => false, 'pull' => true }))
      assert_includes line(report, 'Repository access'), '[FAILED]'
      assert_includes line(report, 'Repository access'), 'owner/repo is not writable (READ)'
    end
  end

  # A REST answer without a repository and permissions establishes nothing, and never crashes doctor.
  def test_a_rest_answer_of_the_wrong_shape_is_a_failed_check
    in_checkout do |root|
      ['null', '[]', '"text"', '{"full_name":"owner/repo"}', 'not json',
       '{"full_name":"owner/repo","permissions":{"admin":false,"push":false,"pull":false}}'].each do |body|
        report, = doctor(root:, runner: rest_runner([], body:))
        assert_includes line(report, 'Repository access'), '[FAILED]', body
      end
    end
  end

  # Only the GraphQL refusal switches to REST; another failure keeps its own report.
  def test_another_github_failure_does_not_try_rest
    in_checkout do |root|
      calls = []
      report, = doctor(root:, runner: rest_runner(calls, view: ['', "HTTP 401: Bad credentials\n", false]))
      assert_includes line(report, 'Repository access'), 'Bad credentials'
      assert_empty rest_calls(calls)
      refute_includes report, 'GitHub GraphQL'
    end
  end

  # A 403 from another endpoint is not the GraphQL refusal.
  def test_a_forbidden_failure_without_the_graphql_endpoint_does_not_try_rest
    in_checkout do |root|
      calls = []
      report, = doctor(root:, runner: rest_runner(calls, view: ['', "HTTP 403: Must have admin rights\n", false]))
      assert_includes line(report, 'Repository access'), 'Must have admin rights'
      assert_empty rest_calls(calls)
    end
  end

  # A 403 from the GraphQL endpoint for another cause, such as SAML enforcement, reads as that cause.
  def test_another_graphql_refusal_quotes_its_own_reason
    in_checkout do |root|
      saml = ['', 'HTTP 403: Resource protected by organization SAML enforcement; grant this token access ' \
                  "(https://api.github.com/graphql)\n", false]
      report, = doctor(root:, runner: rest_runner([], view: saml))
      assert_includes line(report, 'GitHub GraphQL'), "Resource protected by organization SAML enforcement\n"
    end
  end

  # A failed REST read is reported as it is; the GraphQL check claims nothing about REST.
  def test_a_failed_rest_read_keeps_its_own_reason
    in_checkout do |root|
      report, = doctor(root:, runner: rest_runner([], rest: ['', "HTTP 403: Resource not accessible\n", false]))
      assert_includes line(report, 'Repository access'), 'Resource not accessible'
      assert_includes line(report, 'GitHub GraphQL'), '[FAILED]'
      refute_includes line(report, 'GitHub GraphQL'), 'REST'
    end
  end

  # A GitHub App installation token reads the repository, but GraphQL leaves viewerPermission
  # empty and REST reports push false even when the token can write (GITHUB_TOKEN with contents
  # write, probed 2026-12-03). Doctor reports that access as unknown, neither passed nor refused.
  def test_an_installation_token_reports_unknown_write_access
    in_checkout do |root|
      calls = []
      report, = doctor(root:, runner: rest_runner(calls, view: [UNSTATED, '', true], rest: INSTALLED))
      assert_includes line(report, 'Repository access'), '[DEGRADED] Repository access — owner/repo'
      assert_includes calls, [*REST, 'installation/repositories?per_page=1']
    end
  end

  # The probe asks github.com, so it says nothing for a token GitHub refuses or a checkout on another host.
  def test_an_empty_permission_without_a_github_com_installation_fails
    in_checkout do |root|
      refused = ['', "gh: You must authenticate with an installation access token (HTTP 403)\n", false]
      enterprise = UNSTATED.sub('https://github.com', 'https://ghe.example')
      [[UNSTATED, refused], [enterprise, INSTALLED]].each do |view, rest|
        report, = doctor(root:, runner: rest_runner([], view: [view, '', true], rest:))
        assert_includes line(report, 'Repository access'), '[FAILED]', view
      end
    end
  end

  private

  def in_checkout(&) = Dir.mktmpdir(&)

  def rest_runner(calls, view: BLOCKED, permissions: { 'push' => true }, body: nil, rest: nil)
    fallback = stub_gh({})
    body ||= JSON.generate({ 'full_name' => 'owner/repo', 'permissions' => permissions }.compact)
    lambda do |argv, chdir = nil|
      calls << argv
      next view if argv.take(3) == %w[gh repo view]
      next rest || [body, '', true] if rest_calls([argv]).any?

      fallback.call(argv, chdir)
    end
  end

  def rest_calls(calls) = calls.select { |argv| argv.take(4) == REST }

  def line(report, name) = report.lines.find { it.include?(name) }.to_s
end
