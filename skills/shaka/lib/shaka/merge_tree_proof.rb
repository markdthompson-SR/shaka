# frozen_string_literal: true

require 'open3'
require 'tmpdir'

module Shaka
  # Proves a head is exactly a conflict-free merge of a reviewed commit with a newer base.
  #
  # Comparing whole trees covers file modes, binaries, and moved edits, which patch text cannot.
  # The merge runs in a throwaway bare repository that borrows the checkout's objects through
  # `alternates`. Git starts with a cleared environment, and the repository has no config,
  # attributes, template, or hooks, so no merge driver can run: not one a branch selects through
  # .gitattributes, one `merge.default` names, or one injected through GIT_CONFIG_* variables.
  # Only Git's built-in merge runs, and its objects stay in the throwaway repository.
  # `--attr-source` needs Git 2.41 or later.
  class MergeTreeProof
    COMMIT = /\A[0-9a-f]{40}\z/
    EMPTY_TREE = '4b825dc642cb6eb9a060e54bf8d69288fbee4904'
    UNAVAILABLE = 'the commits needed for the proof are not available locally'
    MINIMUM_GIT = [2, 41].freeze
    ISOLATED = { 'GIT_CONFIG_NOSYSTEM' => '1', 'GIT_CONFIG_GLOBAL' => File::NULL, 'GIT_ATTR_NOSYSTEM' => '1',
                 'XDG_CONFIG_HOME' => File::NULL, 'HOME' => File::NULL }.freeze

    # The [major, minor] release a `git version` line names, or nil when it names none.
    def self.git_release(output)
      match = output.to_s.match(/\Agit version (\d+)\.(\d+)/)
      [match[1].to_i, match[2].to_i] if match
    end

    def self.supported_git?(output)
      release = git_release(output)
      !release.nil? && (release <=> MINIMUM_GIT) >= 0
    end

    def initialize(root) = @root = root

    # Returns nil when the proof holds, or why it does not.
    def problem(reviewed:, base:, head:)
      return 'the commits are not full SHAs' unless [reviewed, base, head].all? { |sha| sha.to_s.match?(COMMIT) }
      return "the proof needs Git #{MINIMUM_GIT.join('.')} or later" unless self.class.supported_git?(git_version)

      objects = object_directory
      return UNAVAILABLE unless objects

      Dir.mktmpdir('shaka-merge-proof-') do |scratch|
        @scratch = scratch
        next UNAVAILABLE unless borrow(objects)

        tree_problem(reviewed, base, head)
      end
    end

    private

    def git_version
      output, _error, status = run('git', 'version')
      output if status.success?
    rescue SystemCallError
      nil
    end

    # Only PATH survives from the caller, so GIT_CONFIG_* and similar variables cannot reach Git.
    def run(*) = Open3.capture3({ 'PATH' => ENV.fetch('PATH', '') }.merge(ISOLATED), *, unsetenv_others: true)

    def tree_problem(reviewed, base, head)
      merged, status = merged_tree(base, reviewed)
      return 'the reviewed commit does not merge cleanly with the base' if status == 1
      return UNAVAILABLE unless status&.zero? && merged

      head_tree = tree(head)
      return UNAVAILABLE unless head_tree

      'the head differs from a clean merge of the reviewed commit and the base' unless head_tree == merged
    end

    # Reading the checkout's object location runs no merge machinery.
    def object_directory
      output, _error, status = run('git', '-C', @root, 'rev-parse', '--path-format=absolute', '--git-common-dir')
      File.join(output.strip, 'objects') if status.success? && !output.strip.empty?
    rescue SystemCallError
      nil
    end

    def borrow(objects)
      _output, _error, status = run('git', 'init', '--quiet', '--bare', '--template=', @scratch)
      return false unless status.success?

      # Binary mode, because Windows text mode writes CRLF and Git then looks for a directory ending in CR.
      File.binwrite(File.join(@scratch, 'objects', 'info', 'alternates'), "#{objects}\n")
      true
    rescue SystemCallError
      false
    end

    # Exit 0 is a clean merge and 1 a conflict; anything else means the objects or Git are unusable.
    # Git also exits 1 for a commit it cannot find, so the merge runs only between commits it has.
    def merged_tree(base, reviewed)
      return [nil, nil] unless commit?(base) && commit?(reviewed)

      output, _error, status = git('merge-tree', '--write-tree', '--no-messages', base, reviewed)
      [output.lines.first&.strip, status.exitstatus]
    rescue SystemCallError
      [nil, nil]
    end

    def commit?(sha)
      _output, _error, status = git('rev-parse', '--verify', '--quiet', '--end-of-options', "#{sha}^{commit}")
      status.success?
    end

    def tree(commit)
      output, _error, status = git('rev-parse', '--verify', '--quiet', '--end-of-options', "#{commit}^{tree}")
      output.strip if status.success?
    rescue SystemCallError
      nil
    end

    def git(*) = run('git', '-C', @scratch, "--attr-source=#{EMPTY_TREE}", '-c', "core.attributesFile=#{File::NULL}", *)
  end
end
