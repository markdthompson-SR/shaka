# frozen_string_literal: true

require 'open3'
require 'pathname'
require 'shellwords'
require_relative 'error'
require_relative 'configuration/git_memo'

module Shaka
  # Resolves a repository path against one immutable Git tree using filesystem symlink semantics.
  class TrustedPathResolver
    SYMLINK = %w[120000 blob].freeze
    TREE = %w[040000 tree].freeze
    EXECUTABLE = %w[100755 blob].freeze
    NOT_EXECUTABLE = %w[100644 blob].freeze
    MAX_SYMLINKS = 40

    SAFE_UNQUOTED_PATH = %r{\A[A-Za-z0-9_./-]+\z}
    PRINTABLE_ASCII = /\A[\x20-\x7e]+\z/
    GIT = ->(*arguments) { Open3.capture3('git', *arguments) }

    # The sentence that tells someone how to commit scripts Git stored without the execute bit.
    # Printable ASCII without quote characters is read verbatim inside '...' by both POSIX sh and PowerShell.
    def self.record_execute_bit(paths)
      normalized = paths.map { it.start_with?('-') ? "./#{it}" : it }
      joined, location = format_execute_bit_paths(normalized)
      'Git does not record the execute bit of files added on Windows. ' \
        "#{location}, run `git --literal-pathspecs add --chmod=+x -- #{joined}`, " \
        'which also stages the current content of those files, then commit.'
    end

    def self.format_execute_bit_paths(paths)
      if paths.all? { shared_single_quoted?(it) }
        [paths.map { it.match?(SAFE_UNQUOTED_PATH) ? it : "'#{it}'" }.join(' '), 'From the repository root']
      else
        [paths.shelljoin, 'From the repository root in a POSIX shell (such as Git Bash on Windows)']
      end
    end

    def self.shared_single_quoted?(path)
      path.valid_encoding? && path.match?(PRINTABLE_ASCII) && !path.match?(/['"`]/)
    end
    private_class_method :format_execute_bit_paths, :shared_single_quoted?

    # `git` takes Git arguments and returns stdout, stderr, and status. The local review runner passes
    # one that uses its vetted executable and timeout; other callers use Git from PATH.
    def initialize(root:, sha:, git: GIT)
      @root = root
      @sha = sha
      @git = git
    end

    def entry(path)
      parent = File.dirname(path)
      treeish = parent == '.' ? @sha : "#{@sha}:#{parent}"
      output, _error, status = Configuration::GitMemo.capture([:tree, @git, @root, treeish], @sha) do
        @git.call('-C', @root, 'ls-tree', '-z', treeish)
      end
      return unless status.success? && !output.empty?

      parse_entry(output, File.basename(path))
    end

    def resolve(path)
      @components = path.split('/', -1)
      @resolved = []
      @symlink_hops = 0
      missing = catch(:missing) { walk }
      return missing if missing

      final = @resolved.join('/')
      [final, entry(final)]
    end

    private

    def parse_entry(output, name)
      row = output.split("\0").find { |candidate| candidate.split("\t", 2).last == name }
      return unless row

      metadata, = row.split("\t", 2)
      mode, type, = metadata.split
      [mode, type]
    end

    def walk
      consume(@components.shift) until @components.empty?
      nil
    end

    def consume(component)
      return if ignorable_component?(component)
      return ascend if component == '..'

      candidate = (@resolved + [component]).join('/')
      command_entry = entry(candidate)
      throw(:missing, [candidate, nil]) unless command_entry
      unless command_entry == SYMLINK
        throw(:missing, [candidate, nil]) if @components.any? && command_entry != TREE
        return @resolved << component
      end

      follow(candidate)
    end

    def ignorable_component?(component) = component.empty? || component == '.'

    def ascend
      raise Error, "Trusted command path at #{@sha} must stay inside the repository" if @resolved.empty?

      @resolved.pop
    end

    def follow(path)
      @symlink_hops += 1
      if @symlink_hops > MAX_SYMLINKS
        raise Error, "Trusted command symlink cycle or depth exceeded at #{path} in #{@sha}"
      end

      target = symlink_target(path)
      if !target.valid_encoding? || target.include?("\0") || Pathname.new(target).absolute?
        raise Error, "#{path} at #{@sha} must target a file inside the repository"
      end

      @components.unshift(*target.split('/', -1))
    end

    def symlink_target(path)
      target, error, status = @git.call('-C', @root, 'show', "#{@sha}:#{path}")
      raise Error, "Cannot read trusted symlink #{path} at #{@sha}: #{error.strip}" unless status.success?

      target
    end
  end
end
