# frozen_string_literal: true

require 'open3'
require 'yaml'
require_relative '../repository_config'
require_relative '../review_prompt'
require_relative '../trusted_path_resolver'
require_relative 'git_memo'
require_relative 'layout'

module Shaka
  module Configuration
    # Source selection and immutable Git-tree reads for repository configuration.
    module Sources
      def default_ref(root:)
        refs = %w[origin/HEAD origin/main origin/master]
        refs.find { |ref| commit_exists?(root:, ref:) } ||
          raise(Error, 'Cannot resolve origin/HEAD or origin/main as a trusted commit')
      end

      def resolve_commit(root:, ref:, label:)
        GitMemo.commit([:commit, root, ref], ref) do
          sha, error, status = Open3.capture3('git', '-C', root, 'rev-parse', '--verify', '--end-of-options',
                                              "#{ref}^{commit}")
          raise Error, "Invalid #{label} #{ref}: #{error.strip}" unless status.success?

          sha.strip
        end
      end

      def commit_exists?(root:, ref:)
        _sha, _error, status = Open3.capture3('git', '-C', root, 'rev-parse', '--verify', '--end-of-options',
                                              "#{ref}^{commit}")
        status.success?
      end

      def read_at_commit(root:, sha:, path: Paths::CONTRACT, display_ref: sha)
        GitMemo.commit([:file, root, sha, path], sha) do
          source, error, status = Open3.capture3('git', '-C', root, 'show', "#{sha}:#{path}")
          raise Error, "Cannot read #{path} at #{display_ref}: #{error.strip}" unless status.success?

          source
        end
      end

      PATHSPEC_ENV = %w[GIT_LITERAL_PATHSPECS GIT_GLOB_PATHSPECS GIT_NOGLOB_PATHSPECS GIT_ICASE_PATHSPECS]
                     .to_h { |name| [name, nil] }.freeze

      def contract_at_commit?(root:, ref:, git: ->(*arguments) { Open3.capture3(PATHSPEC_ENV, 'git', *arguments) })
        sha, error, status = git.call('-C', root, 'rev-parse', '--verify', '--end-of-options', "#{ref}^{commit}")
        raise Error, "Invalid trusted ref #{ref}: #{error.strip}" unless status.success?

        sha = sha.strip
        out, ls_error, ls_status = git.call('-C', root, 'ls-tree', '-z', '--full-tree', '-r', sha, '--',
                                            Paths::CONTRACT)
        raise Error, "Cannot inspect #{Paths::CONTRACT} at #{sha}: #{ls_error.strip}" unless ls_status.success?

        !out.empty?
      end

      def entry_at_commit?(sha:, path:, root:)
        _out, status = Open3.capture2e('git', '-C', root, 'cat-file', '-e', "#{sha}:#{path}")
        status.success?
      end

      # Migration reads predecessor shape without applying the current schema.
      def predecessor(root:, sha:, ref: sha)
        source = read_at_commit(root:, sha:, display_ref: ref)
        RepositoryConfig::DuplicateKeys.check(source, filename: Paths::CONTRACT)
        [source, YAML.safe_load(source, permitted_classes: [], permitted_symbols: [], aliases: false)]
      rescue Psych::Exception => e
        raise Error, "Invalid #{Paths::CONTRACT}: #{e.message}"
      end

      # Review instructions intentionally tolerate unrelated, incomplete seam fields.
      def review_at_commit(root:, ref:, git:, capture:, probe:)
        sha = capture.call(git, '-C', root, 'rev-parse', '--verify', '--end-of-options', "#{ref}^{commit}").strip
        # Refuses a contract that is a symlink or not a file.
        Layout.commit(root:, sha:, allow_missing: true, git: probe)
        source = capture.call(git, '-C', root, 'show', "#{sha}:#{Paths::CONTRACT}")
        RepositoryConfig::DuplicateKeys.check(source, filename: Paths::CONTRACT)
        data = YAML.safe_load(source, permitted_classes: [], permitted_symbols: [], aliases: false)
        RepositoryConfig::ReviewerEntry.normalize(RepositoryConfig::PostImplementationSchema.fold(data))
      rescue Psych::Exception => e
        raise Error, "Invalid #{Paths::CONTRACT} at #{sha}: #{e.message}"
      end

      def prompt_at_commit(root:, ref:, path:, git_access:)
        prompt_source(root:, ref:, path:, git_access:)
      end

      # A conventional file may be missing or empty at the commit; the caller then keeps its built-in prompt.
      def optional_prompt_at_commit(root:, ref:, path:, git_access:)
        _resolved, entry = TrustedPathResolver.new(root:, sha: ref, git: git_access.fetch(:resolver)).resolve(path)
        return unless entry

        prompt_source(root:, ref:, path:, git_access:, optional: true)
      end

      def resolved_prompt_path(root:, ref:, path:, git_access:)
        resolved, entry = TrustedPathResolver.new(root:, sha: ref, git: git_access.fetch(:resolver)).resolve(path)
        raise Error, "Review prompt file #{path} is not a file at #{ref}" unless
          entry && entry.last == 'blob' && entry.first != TrustedPathResolver::SYMLINK.first

        git_access[:check]&.call(resolved)
        resolved
      end

      def prompt_source(root:, ref:, path:, git_access:, optional: false)
        resolved = resolved_prompt_path(root:, ref:, path:, git_access:)
        blob = lambda do |option|
          git_access.fetch(:capture).call(git_access.fetch(:executable), '-C', root, 'cat-file', option,
                                          "#{ref}:#{resolved}")
        end
        text = nil
        error = ReviewPrompt.file_error(blob.call('-s').to_i) { text = blob.call('-p') }
        return if optional && error == 'is empty'
        raise Error, "Review prompt file #{path} at #{ref} #{error}" if error

        text
      end

      private :commit_exists?, :resolved_prompt_path, :prompt_source
    end
  end
end
