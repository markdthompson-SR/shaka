# frozen_string_literal: true

require 'json'
require_relative 'audiences'
require_relative 'link_checker'
require_relative 'metadata'
require_relative 'navigation'

module ShakaDocs
  # Formats and prints diagnostics gathered by NavigationCheck.
  module NavigationReport
    MESSAGES = {
      unclassified: ->(v) { "Markdown outside established documentation locations: #{v.join(', ')}" },
      duplicates: ->(v) { "Duplicate publication IDs: #{v.join(', ')}" },
      collisions: ->(v) { "Sources share a site route: #{v.join(', ')}" },
      unsupported_home: ->(_) { 'Overview source must use README.md; the site generates that file when absent.' },
      generated: lambda do |v|
        "Site-generated path: #{v.join(', ')}; edit CHANGELOG.md for release notes, or rename the guide."
      end,
      numbered: lambda do |v|
        "Numbered source paths: #{v.join(', ')}; rename guides and directories without numeric prefixes."
      end,
      overrides: ->(v) { "Site publication overrides are not supported: #{v.join(', ')}" },
      excluded: lambda do |v|
        "Site-excluded Markdown: #{v.join(', ')}; move product guides to visible docs/ paths, " \
          'or move non-site documents to their established destination.'
      end,
      missing: ->(v) { "Missing from docs/sidebars.json: #{v.join(', ')}" },
      stale: ->(v) { "Navigation targets missing pages: #{v.join(', ')}" },
      misplaced: ->(v) { "Move these pages out of docs/reference/ or list them under Reference: #{v.join(', ')}" },
      agent_links: ->(v) { "Link a human guide, not agent instructions: #{v.join(', ')}" },
      broken: ->(v) { "Unresolved links in docs/ and skills/:\n#{v.join("\n")}" },
      malformed: ->(v) { "Figures that do not parse as SVG: #{v.join(', ')}" }
    }.freeze

    module_function

    def emit(problems, out)
      MESSAGES.each do |key, formatter|
        values = problems.fetch(key)
        out.puts(formatter.call(values)) unless values.empty?
      end
      problems.values.any? { |values| !values.empty? }
    end

    def success_message(count)
      "All #{count} published pages are in docs/sidebars.json, reference pages sit under Reference, " \
        'and no page links agent instructions; Markdown links and heading anchors in docs/ and skills/ resolve; ' \
        'figures parse.'
    end
  end

  # Checks sidebar and publication rules for NavigationCheck.
  module NavigationRules
    module_function

    # Site discovery needs lowercase extensions and ignores dot, underscore and planning paths.
    def partition_files(files)
      files.partition do |file|
        !file.match?(/\.mdx?\z/) || file.split('/').any? { |part| part.start_with?('.', '_') } ||
          file.split('/')[0...-1].include?('planning')
      end
    end

    def repeated_values(groups) = groups.values.select { |paths| paths.size > 1 }.flatten

    def numbered_paths(published)
      published.select { |file| file.split('/').any? { |part| part.match?(/\A\d/) } }
    end

    def doc_ids(items) = items.filter_map { |kind, value| value if kind == :doc }

    def sidebar_agent_links(repository, root, all_items)
      targets = all_items.filter_map { |kind, value| value if kind == :url }
      Audiences.agent_targets(repository, File.join(root, 'sidebars.json'), targets)
               .map { |link| "sidebars.json -> #{link}" }
    end
  end

  # Validates docs navigation, site publication rules, audience separation, links, and SVG figures.
  class NavigationCheck
    HANDLED_ERRORS = [JSON::ParserError, KeyError, ArgumentError, Errno::ENOENT,
                      Addressable::URI::InvalidURIError, Psych::Exception].freeze

    def self.run(root, out: $stdout, err: $stderr) = new(root, out:, err:).run

    def initialize(root, out: $stdout, err: $stderr)
      @raw_root = root
      @out = out
      @err = err
    end

    def run
      Inventory.with_cache { perform }
    rescue *HANDLED_ERRORS => e
      @err.puts "Docs navigation check failed: #{e.message}"
      1
    end

    private

    def perform
      setup_inventory!
      navigation = load_navigation!
      doc_paths = collect_doc_paths!
      pages, problems = collect_problems(navigation, doc_paths)
      return 1 if NavigationReport.emit(problems, @out)

      @out.puts NavigationReport.success_message(pages.size)
      0
    end

    def setup_inventory!
      @root = File.expand_path(@raw_root)
      @repository = File.dirname(@root)
      @prefix = "#{File.basename(@root)}/"
      @inventory = Inventory.paths(@repository)
      @indexed = Inventory.symlinks(@repository).map { |path| File.join(@repository, path) }
      reject_symlinks!([@root, File.join(@root, 'sidebars.json')])
      return if @inventory.include?("#{@prefix}sidebars.json")

      raise ArgumentError, "Sidebar must be in the checked inventory: #{@prefix}sidebars.json"
    end

    def load_navigation!
      navigation = JSON.parse(File.read(File.join(@root, 'sidebars.json')))
      raise ArgumentError, 'Expected a sidebar object' unless navigation.is_a?(Hash)

      navigation
    end

    def collect_doc_paths!
      doc_paths = @inventory.filter_map { |file| File.join(@repository, file) if file.start_with?(@prefix) }
      reject_symlinks!(doc_paths)
      doc_paths.select { |path| File.file?(path) }
    end

    def reject_symlinks!(paths)
      components = paths.flat_map { |path| Inventory.components(path, @repository) }.uniq
      aliases = components.select { |path| Inventory.link?(path, @indexed) }
                          .map { |path| path.delete_prefix("#{@repository}/") }
      raise ArgumentError, "Docs sources cannot be symlinks: #{aliases.join(', ')}" unless aliases.empty?
    end

    def collect_problems(navigation, doc_paths)
      files = doc_paths.grep(/\.mdx?\z/i).map { |path| path.delete_prefix("#{@root}/") }
      excluded, published = NavigationRules.partition_files(files)
      publication_ids = published.group_by { |file| file.sub(/\.(md|mdx)\z/, '') }
      pages = publication_ids.keys
      problems = publication_problems(files, excluded, published, publication_ids)
                 .merge(sidebar_problems(navigation, pages, files), link_and_figure_problems(doc_paths))
      [pages, problems]
    end

    def publication_problems(files, excluded, published, publication_ids)
      { unclassified: Audiences.unclassified_documents(@repository),
        duplicates: NavigationRules.repeated_values(publication_ids),
        collisions: NavigationRules.repeated_values(Metadata.route_groups(published | %w[README.md changelog.md])),
        unsupported_home: published & ['README.mdx'],
        generated: publication_ids.fetch('changelog', []),
        numbered: NavigationRules.numbered_paths(published),
        overrides: metadata_overrides(files),
        excluded: }
    end

    def metadata_overrides(files)
      files.filter_map do |file|
        keys = Metadata.overrides(File.read(File.join(@root, file), encoding: 'UTF-8'))
        "#{file} (#{keys.join(', ')})" unless keys.empty?
      end
    end

    def sidebar_problems(navigation, pages, files)
      items_by_sidebar = navigation.transform_values { |sidebar| Navigation.items(sidebar) }
      all_items = items_by_sidebar.values.flatten(1)
      { missing: pages - NavigationRules.doc_ids(items_by_sidebar.fetch('docsSidebar')),
        stale: NavigationRules.doc_ids(all_items) - pages,
        misplaced: navigation.values.flat_map { |sidebar| Navigation.misplaced_reference_pages(sidebar) }.uniq,
        agent_links: collect_agent_links(files, all_items) }
    end

    def collect_agent_links(files, all_items)
      page_agent_links(files) + NavigationRules.sidebar_agent_links(@repository, @root, all_items) +
        files.select { |file| Audiences.agent_entry?("#{@prefix}#{file}") }
    end

    def page_agent_links(files)
      files.flat_map do |file|
        full = File.join(@root, file)
        Audiences.agent_links(@repository, full, File.read(full, encoding: 'UTF-8')).map { |link| "#{file} -> #{link}" }
      end
    end

    def link_and_figure_problems(doc_paths)
      checked_paths = [@repository] + @inventory.flat_map do |file|
        Inventory.components(File.join(@repository, file), @repository)
      end.uniq
      checker = LinkChecker.new(docs: @root, repository: @repository, checked_paths:, aliases: @indexed)
      { broken: checker.broken_links, malformed: checker.malformed_figures(doc_paths) }
    end
  end
end
