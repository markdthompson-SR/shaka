# frozen_string_literal: true

require_relative '../configuration'
require_relative '../prompt_section'
require_relative '../repository_config/excluded_paths'

module Shaka
  # Diff and blob scan that catches moves, copies, and exact overwrites across excluded paths.
  module LocalReviewExclusionScan
    # Empty SHA-1 and SHA-256 Git blobs, so an empty .gitkeep never pairs with a new empty file.
    EMPTY_BLOBS = %w[
      e69de29bb2d1d6434b8b29ae775ad8c2e48c5391
      473a0f4c3be8a93681a267e3b1e9a7dcda1185436fe141f7749120a303721813
    ].freeze

    private

    def moved_across_boundary?(entry)
      return false if EMPTY_BLOBS.include?(entry[:old_oid])

      entry[:target] && excluded_path?(entry[:source]) != excluded_path?(entry[:target]) &&
        (entry[:status].start_with?('R') || excluded_path?(entry[:source]))
    end

    # Catches exact overwrites of any size or similarity, which Git's -B break threshold skips.
    def copied_excluded_blob?(entry)
      dest = entry[:target] || entry[:source]
      !excluded_path?(dest) && entry[:new_oid] != entry[:old_oid] &&
        !entry[:new_oid].match?(/\A0+\z/) && excluded_blobs.include?(entry[:new_oid])
    end

    # Raw entries hold old/new blob IDs and status; -B breaks rewrites over tracked files, -l0 lifts the limit.
    def changed_files
      @changed_files ||= parse_raw_diff(capture(git_executable, '-C', root, 'diff', '--no-ext-diff', '--raw',
                                                '--no-abbrev', '-z', '-B', '--find-renames', '--find-copies-harder',
                                                '-l0', "#{@options[:base]}...#{head}", '--'))
    end

    def parse_raw_diff(raw)
      fields = raw.b.split("\0".b)
      files = []
      until fields.empty?
        _, _, old_oid, new_oid, status = fields.shift.split
        source, target = fields.shift(status.match?(/\A[RC]/) ? 2 : 1)
        files << { old_oid:, new_oid:, status:, source:, target: }
      end
      files
    end

    # Non-empty regular-file blobs under excluded paths at merge-base or head.
    def excluded_blobs
      @excluded_blobs ||= [merge_base, head].uniq.flat_map { |commit| commit_excluded_blobs(commit) }.to_set
    end

    def commit_excluded_blobs(commit)
      raw = capture(git_executable, '-C', root, '--literal-pathspecs', 'ls-tree', '--full-tree', '-r', '-l', '-z',
                    commit, '--', *excluded_paths)
      raw.b.split("\0".b).filter_map do |entry|
        mode, type, oid, size = entry.split("\t".b, 2).first.split
        oid if mode.start_with?('100') && type == 'blob' && size.to_i.positive?
      end
    end

    def merge_base
      @merge_base ||= capture(git_executable, '-C', root, 'merge-base', @options[:base], head).strip
    end
  end

  # Keeps the paths trusted settings name out of everything a local reviewer receives.
  module LocalReviewExclusions
    include LocalReviewExclusionScan

    LABEL = RepositoryConfig::ExcludedPaths::LABEL
    # Claude's file tools stay in the export, a launch check proves Codex's sandbox does, and
    # OpenRouter receives only the prompt. No other adapter is known to hold the boundary.
    CONFINED = %w[anthropic/claude openai/codex deepseek/openrouter].freeze
    # Claude's other built-in tools can message another session or change worktree.
    CLAUDE_TOOLS = %w[--tools Read,Grep,Glob].freeze
    CODEX_COVERAGE = 'Read-only file lookup in an export of the reviewed commit, the only repository files a ' \
                     'launch check let Codex open; actual inspection coverage is UNKNOWN. Git history and test ' \
                     'execution are unavailable.'

    private

    # Only team settings count: the trusted commit always, and a settings preview, which can add paths but not
    # drop them.
    def excluded_paths
      @excluded_paths ||= [trusted_review, (effective_review if preview_ref)]
                          .compact.flat_map { |review| RepositoryConfig::ExcludedPaths.from(review) }.uniq
    end

    # Only a real, untracked file is individual settings; a path through a tracked link is the change's own.
    def refuse_individual_exclusions!
      contract = File.join(root, relative = Configuration::Paths::CONTRACT)
      return unless File.file?(contract) && File.realpath(contract) == File.join(File.realpath(root), relative)
      return unless capture(git_executable, '-C', root, 'ls-files', contract).empty?
      return unless RepositoryConfig::ExcludedPaths.named_in?(contract)

      raise Shaka::Error, "#{LABEL} works only in team settings. Remove it from your individual settings."
    end

    def exclusions? = excluded_paths.any?

    def excluded_path?(path) = excluded_paths.any? { |excluded| covers?(excluded, path) }

    # Compared as bytes, because Git path names need not be UTF-8. A directory covers its files.
    def covers?(excluded, path) = path.b == excluded.b || path.b.start_with?("#{excluded}/".b)

    def enforce_exclusions!
      refuse_individual_exclusions!
      return unless exclusions?

      unless CONFINED.include?(reviewer)
        raise Shaka::Error, "#{LABEL} is set, and Shaka cannot keep those files from #{reviewer}. " \
                            "Choose #{confined_choices}."
      end
      refuse_moved_content!
      @options[:claude_tools] = CLAUDE_TOOLS
    end

    def confined_choices = 'claude, codex, or openrouter'

    # A move or copy would carry an excluded file's contents into the diff under an allowed name.
    def refuse_moved_content!
      moved = changed_files.find { |entry| moved_across_boundary?(entry) || copied_excluded_blob?(entry) }
      return unless moved

      path = moved[:target] ? moved.values_at(:source, :target).map(&:inspect).join(' to ') : moved[:source].inspect
      raise Shaka::Error, "This change moves or copies a file across the #{LABEL} boundary " \
                          "(#{path}), so its contents would reach the " \
                          'reviewer. Exclude both paths on the default branch, or have a person review the change.'
    end

    # The trusted entries this change edits. A branch chooses its own file names, so those stay out of the
    # prompt's instructions and the published coverage.
    def changed_exclusions
      paths = changed_files.flat_map do |entry|
        entry[:status].start_with?('C') ? [entry[:target]] : [entry[:source], entry[:target]].compact
      end
      excluded_paths.select { |excluded| paths.any? { |path| covers?(excluded, path) } }
    end

    # Git applies an exclusion to the whole diff when no other path is given.
    def exclusion_pathspecs = excluded_paths.map { |path| ":(top,exclude,literal)#{path}" }

    # Trusted instructions enter the prompt whole, so a file cannot be both.
    def refuse_excluded_instructions!(path)
      raise Shaka::Error, "#{path} holds review instructions and is also in #{LABEL}; remove it from one." if
        path && excluded_path?(path)
    end

    # The check sees the file a link resolves to, because that file's contents enter the prompt.
    def prompt_access
      { executable: git_executable, capture: method(:capture), resolver: method(:bounded_git),
        check: method(:refuse_excluded_instructions!) }
    end

    def source_context(marker)
      return super unless exclusions?

      changed = changed_exclusions
      edits = changed.empty? ? '' : " This change also edits files under #{changed.to_json}."
      text = "EXCLUDED FILES: The repository keeps these paths out of this review: #{excluded_paths.to_json}. " \
             "They are missing from the diff and the source.#{edits} Do not look for them, guess their contents, " \
             "or report their absence as a defect.\n\n"
      [*super, PromptSection.new("built-in: files #{LABEL} leaves out", text)]
    end

    def coverage
      return super unless exclusions?

      "#{reviewer == 'openai/codex' ? CODEX_COVERAGE : super} #{exclusion_coverage}"
    end

    # Stated from the diff and settings, so it appears even when the reviewer's report omits it.
    def exclusion_coverage
      return unless exclusions?

      ["Not reviewed, by #{LABEL}: #{public_names(excluded_paths)}.", changed_gap, unmatched_gap].compact.join(' ')
    end

    def changed_gap
      changed = changed_exclusions
      "Coverage gap: this change edits excluded files no reviewer saw, under #{public_names(changed)}." if changed.any?
    end

    # A misspelled path protects nothing, so it must not read as protection.
    def unmatched_gap
      unmatched = (excluded_paths - changed_exclusions)
                  .reject { |path| [@options[:base], head].any? { |commit| tracked?(commit, path) } }
      return if unmatched.empty?

      "Excluded paths that match no tracked file, so they protect nothing: #{public_names(unmatched)}."
    end

    def tracked?(commit, path)
      !capture(git_executable, '-C', root, '--literal-pathspecs', 'ls-tree', '--full-tree', '-z', commit, '--',
               path).empty?
    end

    # Coverage is published, and a settings preview is private to its owner.
    def public_names(paths)
      return "#{paths.size} named in private settings" if preview_ref

      paths.map { |path| path.scrub.inspect }.join(', ')
    end
  end
end
