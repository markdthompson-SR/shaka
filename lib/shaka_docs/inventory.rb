# frozen_string_literal: true

require 'open3'

module ShakaDocs
  # Keep listed paths and Git link modes available before any filesystem read filters.
  module Inventory
    module_function

    # Caches read-only git ls-files output for one check run (assumes no git index mutation while
    # active) so repeated inventory queries avoid redundant spawns, restoring prior state in ensure.
    def with_cache
      previous = Thread.current[:shaka_docs_inventory_cache]
      Thread.current[:shaka_docs_inventory_cache] = {}
      yield
    ensure
      Thread.current[:shaka_docs_inventory_cache] = previous
    end

    def paths(repository)
      listed = if git?(repository)
                 require_full_checkout(repository)
                 git_output(repository, '--cached', '--others', '--exclude-standard').split("\0")
               else
                 Dir.glob('**/*', File::FNM_DOTMATCH, base: repository)
               end
      listed.uniq
    end

    def require_full_checkout(repository)
      skipped = skipped_paths(repository).any? { |path| path.match?(%r{\A(?:docs|skills)/}) }
      return unless skipped

      raise ArgumentError, 'Documentation validation requires a full checkout of docs/ and skills/; ' \
                           'sparse/skip-worktree source paths are present.'
    end

    def skipped_paths(repository)
      git_output(repository, '-t').split("\0").filter_map do |entry|
        entry.delete_prefix('S ') if entry.start_with?('S ')
      end
    end

    def symlinks(repository)
      return [] unless git?(repository)

      git_output(repository, '--stage').split("\0").filter_map do |entry|
        entry.split("\t", 2)[1] if entry.start_with?('120000 ')
      end
    end

    def files(repository, pattern)
      indexed = symlinks(repository).map { |path| File.join(repository, path) }
      paths(repository).grep(pattern).select { |file| source_file?(repository, file, indexed) }
    end

    def source_file?(repository, file, indexed)
      path = File.join(repository, file)
      if aliased?(File.dirname(path), repository, indexed)
        raise ArgumentError, "Source aliases are not supported: #{file}"
      end

      if link?(path, indexed)
        return false if !indexed.include?(path) && !File.exist?(path)

        raise ArgumentError, "Source aliases are not supported: #{file}"
      end

      File.file?(path)
    end

    def components(path, repository)
      parts = []
      prefix = "#{repository.delete_suffix('/')}/"
      while path != repository && path.start_with?(prefix)
        parts << path
        path = File.dirname(path)
      end
      parts
    end

    def aliased?(path, repository, indexed)
      components(path, repository).reverse.any? { |part| link?(part, indexed) }
    end

    def link?(path, indexed) = indexed.include?(path) || File.symlink?(path)

    def git?(repository) = File.exist?(File.join(repository, '.git'))

    def git_output(repository, *options)
      cache = Thread.current[:shaka_docs_inventory_cache]
      key = [repository, options]
      return cache[key] if cache&.key?(key)

      output, error, status = Open3.capture3('git', '-C', repository, 'ls-files', *options, '-z')
      raise ArgumentError, "Cannot inventory documentation: #{error}" unless status.success?

      cache[key] = output if cache
      output
    end
  end
end
