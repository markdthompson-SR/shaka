# frozen_string_literal: true

require 'json'
require_relative 'check'
require_relative '../graphql_refusal'

module Shaka
  class Doctor
    # Whether this account can publish to the checkout's GitHub repository.
    class RepositoryAccess
      include Check

      WRITER = %w[ADMIN MAINTAIN WRITE].freeze
      # REST reports permissions as booleans; the strongest true one names the role.
      REST_ROLES = { 'admin' => 'ADMIN', 'maintain' => 'MAINTAIN', 'push' => 'WRITE', 'triage' => 'TRIAGE',
                     'pull' => 'READ' }.freeze

      GRAPHQL_GUIDANCE = 'Fix the cause GitHub names, or finish pull requests from a session where GitHub ' \
                         'GraphQL works. Here `shaka pr` reads status and `shaka pr open` opens the PR; finishing it ' \
                         'still needs GraphQL.'

      INSTALLATION_READ = 'installation/repositories?per_page=1'
      INSTALLATION_GUIDANCE = 'Commands that find their own comments refuse an app token, because every run of the ' \
                              'app shares its bot account. Push the branch and publish from gh signed in as a person.'

      # `run` takes an argv and a chdir keyword and returns stdout, stderr, and success, like Checks#run.
      def initialize(root:, run:)
        @root = root
        @run = run
      end

      # This answers authentication and permission together, for the one repository that
      # matters, so a stale credential on an unrelated host cannot block a usable setup.
      # Any unresolved repository is a failure: doctor must never pass write access it did
      # not establish. When GitHub refuses GraphQL, a second check reports the refusal, which
      # still stops the commands that need GraphQL.
      def call
        out, error, ok = @run.call(['gh', 'repo', 'view', '--json', 'nameWithOwner,url,viewerPermission'], chdir: @root)
        return [graphql_permission(JSON.parse(out))] if ok
        return [rest_repository_access, graphql_refused(error)] if GraphqlRefused.refusal?(error)

        [unreachable_repository(first_line(error), error:)]
      rescue JSON::ParserError
        [unreachable_repository('gh returned a response that is not repository JSON')]
      end

      private

      # `gh repo view` needs GraphQL, so REST reads the repository gh would have viewed: gh fills
      # `{owner}/{repo}` from the same remotes and `gh repo set-default` target, without GraphQL.
      # The refusal came from github.com, so the read stays there whatever GH_HOST names.
      def rest_repository_access
        out, error, ok = @run.call(['gh', 'api', '--hostname', 'github.com', 'repos/{owner}/{repo}'], chdir: @root)
        ok ? rest_permission(JSON.parse(out)) : unreachable_repository(first_line(error), error:)
      rescue JSON::ParserError
        unreachable_repository('gh returned a response that is not repository JSON')
      end

      # GitHub leaves viewerPermission empty for an app installation token. REST reports push false for
      # one even when it can write, so its access stays unknown: degraded, never healthy.
      def graphql_permission(parsed)
        repository = stated(parsed, 'nameWithOwner')
        level = stated(parsed, 'viewerPermission')
        return installation_access(repository) if repository && !level && parsed['viewerPermission'] == '' &&
                                                  github_com?(parsed)

        permission(repository, level)
      end

      # The probe runs on github.com, so it speaks for the checkout only when gh resolved it there.
      def installation_access(repository)
        _, _, ok = @run.call(['gh', 'api', '--hostname', 'github.com', INSTALLATION_READ], chdir: @root)
        return permission(repository, nil) unless ok

        check('Repository access', 'degraded',
              "#{repository} is readable with a GitHub App installation token; GitHub does not report its write access",
              guidance: INSTALLATION_GUIDANCE)
      end

      def github_com?(parsed) = stated(parsed, 'url').to_s.start_with?('https://github.com/')

      def rest_permission(parsed)
        permission(stated(parsed, 'full_name'), rest_role(parsed), source: ' (read over REST)')
      end

      def rest_role(parsed)
        permissions = parsed['permissions'] if parsed.is_a?(Hash)
        REST_ROLES.find { |key, _| permissions[key] == true }&.last if permissions.is_a?(Hash)
      end

      # GitHub's own reason, up to the first clause, so a refusal for another cause such as SSO
      # enforcement reads as that cause.
      def graphql_refused(error)
        check('GitHub GraphQL', 'failed', "GitHub refused GraphQL here: #{first_line(error).split(/;\s/, 2).first}",
              guidance: GRAPHQL_GUIDANCE)
      end

      def unreachable_repository(reason, error: reason)
        guidance = if sandbox_blocked?(error)
                     sandbox_guidance('GitHub CLI', '~/.config/gh')
                   else
                     'Run doctor inside the checkout you publish from, and sign in with `gh auth login`.'
                   end
        check('Repository access', 'failed', "no writable GitHub repository resolved here: #{reason}", guidance:)
      end

      # Healthy has to name the repository and the permission it actually saw; a response
      # missing either one establishes nothing, however well-formed its JSON is.
      def permission(repository, level, source: '')
        return unreachable_repository('gh did not report a repository and a permission') unless repository && level
        if WRITER.include?(level)
          return check('Repository access', 'healthy', "#{repository} is writable as #{level}#{source}")
        end

        check('Repository access', 'failed', "#{repository} is not writable (#{level})",
              guidance: 'Use an account with write access, or re-authenticate with `gh auth login`.')
      end

      # Present, a string, and not blank: anything less states nothing.
      def stated(parsed, field)
        value = parsed[field] if parsed.is_a?(Hash)
        value if value.is_a?(String) && !value.empty?
      end
    end
  end
end
