# frozen_string_literal: true

require 'json'
require 'open3'
require 'rbconfig'
require_relative '../error'
require_relative 'claude_stop_hook_process'

module Shaka
  # A Claude Code Stop hook. When the session's checkout is on a branch Shaka pushed and that branch has
  # an open PR, it runs `handoff` and, if work is owed, exits 2 so Claude Code sends the list back to the
  # agent instead of ending the turn. It reminds once per turn and fails open: any lookup it cannot
  # finish lets the turn end.
  class ClaudeStopHook
    ALLOW = 0
    BLOCK = 2
    HELPER = ClaudeStopHookProcess::HELPER
    USAGE = 'Usage: shaka claude-stop-hook < STOP_HOOK_INPUT_JSON'
    GITHUB = %r{\A(?:https://|ssh://git@|git@)github\.com[:/]([^/\s]+)/([^/\s]+?)(?:\.git)?/?\z}
    SHA = /\A\h{40}\z/
    DEFAULT = 'query($owner:String!,$name:String!){repository(owner:$owner,name:$name)' \
              '{defaultBranchRef{name target{oid}}}}'

    def self.run(arguments, input: $stdin, error: $stderr)
      if arguments.include?('--help')
        puts USAGE
        return ALLOW
      end

      status, message = new.call(input.read)
      error.puts(message) if message
      status
    end

    def initialize(runner: ClaudeStopHookProcess::RUNNER, runtime: ClaudeStopHookProcess::RUNTIME,
                   push_url: ClaudeStopHookProcess::PUSH_URL)
      @runner = runner
      @runtime = runtime
      @resolve_push_url = push_url
    end

    # Returns [exit status, message for Claude Code or nil].
    def call(text)
      payload = JSON.parse(text)
      return [ALLOW, nil] unless payload.is_a?(Hash) && payload['stop_hook_active'] != true

      check(payload['cwd'].is_a?(String) ? payload['cwd'] : Dir.pwd)
    rescue JSON::ParserError, SystemCallError, Error
      [ALLOW, nil]
    end

    private

    def check(cwd)
      @root, @env, @git, @gh = @runtime.call(cwd)
      pushed = @gh && marker
      return [ALLOW, nil] unless pushed

      owed = owed(pushed)
      owed.nil? || owed.empty? ? [ALLOW, nil] : [BLOCK, message(owed)]
    end

    # The head `branch push` records marks a Shaka task branch; without it no network call runs.
    def marker
      @branch = current_branch
      pushed = @branch && git('config', '--local', '--get', "branch.#{@branch}.shakaAcceptedHead")
      pushed if pushed&.match?(SHA)
    end

    # The full ref, since --short spells a branch shadowed by a same-named tag as heads/NAME.
    def current_branch = git('symbolic-ref', '--quiet', 'HEAD')&.then { it[%r{\Arefs/heads/(.+)\z}, 1] }

    # nil when a lookup fails or the worktree left the branch, so the turn ends.
    def owed(pushed)
      repository = origin_repository
      @pull = repository && open_pull(repository)
      ref = @pull && default_head(repository)
      items = ref && handoff_items(repository, pushed, ref)
      local = items && unpushed(pushed)
      items + local if local && current_branch == @branch
    end

    # The repository `branch push` sends the branch to, resolved and checked as it does, so a GH_REPO, gh default,
    # or URL rewrite never points the lookup or the fetch elsewhere.
    def origin_repository
      @push_url = @resolve_push_url.call(@root, @branch, @env, @git)
      match = @push_url&.match(GITHUB)
      "#{match[1]}/#{match[2]}" if match
    end

    def open_pull(repository)
      # By head branch, since gh pr view reads a numeric branch name as a PR number. The list holds forks'
      # same-named branches too, so it reads past gh's default 30.
      list = parse(command(@gh, 'pr', 'list', '--repo', repository, '--head', @branch, '--state', 'open',
                           '--limit', '1000',
                           '--json', 'number,url,state,headRefName,headRepository,headRepositoryOwner'))
      return unless list.is_a?(Array)

      # A fork's PR from a same-named branch is not this branch's PR.
      eligible = list.select { |found| ClaudeStopHookProcess.own_pull?(found, @branch, repository) }
      eligible.first if eligible.one?
    end

    # The default branch's live commit, fetched when this checkout lacks it, so handoff reads current policy.
    def default_head(repository)
      owner, name = repository.split('/', 2)
      found = parse(command(@gh, 'api', 'graphql', '-f', "query=#{DEFAULT}", '-f', "owner=#{owner}",
                            '-f', "name=#{name}"))
      branch = found.is_a?(Hash) && found.dig('data', 'repository', 'defaultBranchRef')
      return unless branch.is_a?(Hash)

      live = branch.dig('target', 'oid').to_s
      live if live.match?(SHA) && (present?(live) || fetched?(live))
    end

    def present?(sha) = git('rev-parse', '--verify', '--quiet', "#{sha}^{commit}")

    # From the repository that reported the commit; only the objects arrive, with no ref or FETCH_HEAD change.
    def fetched?(sha)
      git('fetch', '--quiet', '--no-tags', '--no-write-fetch-head', '--no-recurse-submodules',
          @push_url, sha) && present?(sha)
    end

    def handoff_items(repository, pushed, ref)
      report = parse(command(RbConfig.ruby, '--disable-gems', '--disable-rubyopt', HELPER, 'handoff', repository,
                             @pull.fetch('number').to_s, '--head', pushed, '--root', @root, '--ref', ref))
      # A PR that closed while the hook ran owes nothing more.
      return unless report.is_a?(Hash) && report['state'] == 'OPEN' && report['owed'].is_a?(Array)

      report['owed'].map(&:to_s)
    end

    def unpushed(pushed)
      local = git('show-ref', '--verify', '--hash', "refs/heads/#{@branch}")
      return unless local&.match?(SHA) && present?(local)
      return [] if local == pushed

      ["Local commit #{local[0, 7]} is not the head this checkout pushed; push or reconcile it."]
    end

    def message(owed)
      ["Shaka: #{@pull.fetch('url')} still owes work before this turn ends:", *owed.map { "- #{it}" },
       'Settle each item and run handoff again before stopping.',
       'If an item does not apply, such as a monitor that will wake this session, say why and stop.'].join("\n")
    end

    def git(*) = command(@git, '-C', @root, *)

    def command(*command) = @runner.call(@env, *command, chdir: @root)&.strip

    def parse(text) = ClaudeStopHookProcess.parse(text)
  end
end
