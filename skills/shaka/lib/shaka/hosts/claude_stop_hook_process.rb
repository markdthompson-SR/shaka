# frozen_string_literal: true

require 'json'
require 'open3'
require_relative '../branch_head/destination'

module Shaka
  # How the Claude Code Stop hook finds its tools and runs them: git and gh come from a PATH without the
  # checkout's directories, so a git or gh committed in a checkout never runs at turn end.
  module ClaudeStopHookProcess
    HELPER = File.expand_path('../../../scripts/shaka.rb', __dir__)

    # Commands run with an environment whose PATH leaves out the checkout; a failure returns nil.
    RUNNER = lambda do |env, *command, chdir:|
      output, status = Open3.capture2(env, *command, chdir:, err: File::NULL)
      # handoff exits 2 when work is owed and still prints its report.
      owed = command.include?(HELPER) && status.exitstatus == 2
      # A hook process may have no UTF-8 locale, and handoff's report is UTF-8.
      output.force_encoding(Encoding::UTF_8).scrub if status.success? || owed
    rescue SystemCallError
      nil
    end

    # The checkout root, an environment, and absolute git and gh found outside the checkout, so a git or gh
    # committed in a checkout never runs at turn end. The root is found without running git.
    RUNTIME = lambda do |cwd|
      root = BranchHead::Destination.worktree_root(File.realpath(cwd))
      env, git = BranchHead::Destination.runtime(root)
      gh = LocalReviewPathGuard.safe_executable(env.fetch('PATH'), 'gh', root)
      # gh reads github.com and the PR's repository, never a GH_HOST or GH_REPO default.
      [root, env.merge('GH_HOST' => 'github.com', 'GH_REPO' => nil), git, gh] if gh
    end

    # origin's push URL, refused when it is ambiguous or a rewrite would send the branch elsewhere.
    PUSH_URL = lambda do |root, branch, env, git|
      BranchHead::Destination.new(root:, branch:, runtime: [env, git]).url
    end

    # An open PR from this branch in the repository it is pushed to, from gh pr list's JSON.
    def self.own_pull?(found, branch, repository)
      return false unless found.is_a?(Hash)

      head = "#{found.dig('headRepositoryOwner', 'login')}/#{found.dig('headRepository', 'name')}"
      found['state'] == 'OPEN' && found['headRefName'] == branch && head.casecmp?(repository)
    end

    # Command output as JSON, or nil when it is missing or unreadable.
    def self.parse(text)
      JSON.parse(text) if text && !text.empty?
    rescue JSON::ParserError
      nil
    end
  end
end
