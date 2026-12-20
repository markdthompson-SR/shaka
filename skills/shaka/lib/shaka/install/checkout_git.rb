# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'tmpdir'
require_relative 'refusal'

module Shaka
  module Install
    # Inspects incoming revisions without exposing them through the installation links.
    module CheckoutGit
      AUTHENTICATION_ENV = %w[GIT_SSH GIT_SSH_COMMAND GIT_SSH_VARIANT GIT_ASKPASS GIT_TERMINAL_PROMPT
                              GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM GIT_CONFIG_NOSYSTEM].freeze

      # stage writes its worktree's path here before creating it, so a killed update leaves proof of what it
      # made. Only that path is removed; a worktree no record names is a person's, whatever its path.
      STAGING_RECORD = 'shaka-update-staging'
      STAGING_PATH = %r{/shaka-update\d{8}-\d+-[a-z0-9]+/source\z}

      # Git variables to clear, except those kept. Windows reads a variable's name in any case, so git_dir
      # is cleared as GIT_DIR is; status and repair share this, so both read the same checkout.
      def self.environment(kept = [], names = ENV.keys)
        names.grep(/\AGIT_/i).reject { |name| kept.include?(name.upcase) }.to_h { |name| [name, nil] }
      end

      def revision = git('rev-parse', 'HEAD')

      # A killed update skips stage's cleanup. The caller holds the checkout lock, so no update is using it.
      def clear_staging
        path = staging_path
        return unless path

        remove_staging(path)
        Dir.rmdir(File.dirname(path))
      rescue SystemCallError
        nil
      end

      private

      # The recorded path, or nil when no update is staging. A record naming another kind of path is ignored.
      def staging_path
        path = File.read(staging_record).strip
        path if path.match?(STAGING_PATH)
      rescue SystemCallError
        nil
      end

      def staging_record = File.join(@root, '.git', STAGING_RECORD)

      # The second --force removes a worktree Git still marks locked because the kill came during worktree add.
      def remove_staging(path)
        registered = git('worktree', 'list', '--porcelain').lines.map(&:chomp).include?("worktree #{path}")
        git('worktree', 'remove', '--force', '--force', path) if registered
        FileUtils.rm_f(staging_record)
      end

      def advance(candidate)
        git('merge', '--quiet', '--ff-only', candidate)
      rescue ArgumentError
        write_record(@record.except('pending_revision')) if revision == @record['revision']
        raise
      end

      def stage(candidate)
        Dir.mktmpdir('shaka-update') do |directory|
          path = File.join(File.realpath(directory), 'source')
          File.write(staging_record, "#{path}\n", perm: 0o600)
          begin
            git('worktree', 'add', '--quiet', '--detach', path, candidate)
            yield path
          ensure
            remove_staging(path)
          end
        end
      end

      # Clone and fetch fail the same way for a misspelled branch and an unreachable repository, and Git's wording
      # changes with version and locale, so the refusal names both causes and the ls-remote command that shows
      # which one it is. That command runs where Git ran, so a relative repository path names the same repository,
      # and -- keeps a repository that starts with a hyphen from being read as an option.
      def reaching(remote)
        yield
      rescue ArgumentError
        shown = Refusal.url(@repository)
        list = Refusal.command('git', '-C', @root, 'ls-remote', '--heads', '--', Refusal.url(remote))
        raise ArgumentError, Refusal.message(
          "Installation could not get branch #{@branch} from #{shown}",
          'Git could not download it; the branch may not exist there, or the repository may be unreachable',
          Refusal.decide('which branch to use or how to restore access',
                         'to list its branches or see why it cannot be reached', list)
        )
      end

      def git(*, like: nil)
        output, error, status = run_git(*, like:)
        raise ArgumentError, "Installation Git operation failed: #{error.strip}" unless status.success?

        output.strip
      end

      # For a caller that reads Git's answer from its exit status. like names the Git command whose environment
      # this one shares, so a checkout that finishes a clone reads the settings the clone read.
      def run_git(*arguments, like: nil)
        preserved = %w[clone fetch ls-remote].include?(like || arguments.first) ? AUTHENTICATION_ENV : []
        Open3.capture3(CheckoutGit.environment(preserved), 'git', '-c', "core.hooksPath=#{File::NULL}",
                       '-c', 'submodule.recurse=false', '-C', @root, *arguments, umask: 0o022)
      end
    end
  end
end
