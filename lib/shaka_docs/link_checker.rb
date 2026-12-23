# frozen_string_literal: true

require 'rexml/document'
require_relative 'audiences'
require_relative 'inventory'

module ShakaDocs
  # Parses emitted GitHub documentation references in Markdown and Ruby sources.
  module EmittedReferences
    # Code prints these into user output, so a heading rename in a docs-only PR would break them silently.
    # Preserve the established ASCII source-reference guard; rendered Markdown links use the parser.
    EMITTED_DOCS = %r{shakacode/shaka/blob/[^/\s]+/docs/([\w./-]+\.mdx?)(?:#([\w-]+))?}

    module_function

    def targets(text, path)
      (path.match?(/\.mdx?\z/i) ? markdown_source_references(text) : source_references(text)).uniq
    end

    def source_references(text)
      text.scan(EMITTED_DOCS).map { |page, anchor| ["docs/#{page}", anchor] }
    end

    def markdown_source_references(text)
      links = Audiences.links(text, unique: false)
      destinations = links.tally.select { |target, _| github_document_reference(target) }
      legacy = text.to_enum(:scan, EMITTED_DOCS).filter_map do
        match = Regexp.last_match
        ["docs/#{match[1]}", match[2]] unless parsed_markdown_reference?(text, match, destinations)
      end
      links.filter_map { |target| emitted_document_target(target) } + legacy
    end

    def parsed_markdown_reference?(text, match, destinations)
      return false if destinations.empty?

      # A destination gains the marker; breaking a reference label only removes a link.
      changed = Audiences.links(text.dup.insert(match.begin(1), '0'), unique: false).tally
      destinations.any? { |target, count| marked_match?(target, count, changed, destinations) }
    end

    def marked_match?(target, count, changed, destinations)
      return false unless changed.fetch(target, 0) < count

      changed.any? do |replacement, occurrences|
        occurrences > destinations.fetch(replacement, 0) && marked_destination?(target, replacement)
      end
    end

    def marked_destination?(target, replacement)
      insertion = target.each_char.zip(replacement.each_char).take_while { |left, right| left == right }.size
      replacement == target.dup.insert(insertion, '0')
    end

    def github_web_url?(uri)
      [nil, 'http', 'https'].include?(uri.scheme&.downcase) && uri.host.to_s.delete_prefix('www.') == 'github.com'
    end

    def github_document_reference(target)
      uri = Audiences.url(target)
      return unless github_web_url?(uri)

      parts = uri.path.split('/', 6)
      return unless parts.size == 6 && parts[1, 3].map(&:downcase) == %w[shakacode shaka blob]

      page = URI::DEFAULT_PARSER.unescape(parts.last)
      [page, uri.fragment, URI::DEFAULT_PARSER.unescape(parts[4])] if page.start_with?('docs/')
    rescue Addressable::URI::InvalidURIError
      nil
    end

    def emitted_document_target(target)
      reference = github_document_reference(target)
      reference.first(2) if reference&.first&.match?(/\.mdx?\z/) && reference[2] == 'main'
    end
  end

  # Checks Markdown links, heading anchors, emitted GitHub doc references, and SVG figures.
  class LinkChecker
    SVG_NAMESPACE = 'http://www.w3.org/2000/svg'
    COMMONMARKER_OPTIONS = { extension: { front_matter_delimiter: '---', footnotes: true } }.freeze

    def initialize(docs:, repository:, checked_paths:, aliases:)
      @docs = File.expand_path(docs)
      @repository = repository
      @checked_paths = checked_paths
      @aliases = aliases
      @anchors = {}
    end

    def broken_links
      markdown = markdown_files
      sources = markdown | emitted_sources
      markdown.flat_map { |path| broken_relative_links(path) } +
        sources.flat_map { |path| broken_emitted_links(path) }
    end

    # The classifier accepts any name under img/, so the scan includes hidden paths and .SVG.
    def malformed_figures(paths)
      figures = paths.filter_map { |path| path.delete_prefix("#{@docs}/") if path.start_with?("#{@docs}/img/") }
      figures.grep(/\.svg\z/i).reject { |file| valid_svg?(File.join(@docs, file)) }
    end

    private

    def valid_svg?(path)
      root = REXML::Document.new(File.read(path, encoding: 'UTF-8')).root
      root&.name == 'svg' && root.namespace == SVG_NAMESPACE
    rescue REXML::ParseException
      false
    end

    def heading_ids(text)
      html = Commonmarker.to_html(text, options: COMMONMARKER_OPTIONS)
      Nokogiri::HTML5.fragment(html).css('h1[id], h2[id], h3[id], h4[id], h5[id], h6[id]').map { |node| node['id'] }
    end

    def explicit_anchors(text)
      ids = []
      Commonmarker.parse(text, options: COMMONMARKER_OPTIONS).walk do |node|
        next unless %i[html_inline html_block].include?(node.type)

        fragment = Nokogiri::HTML5.fragment(node.literal)
        ids.concat(fragment.css('a[id], a[name]').flat_map { |anchor| [anchor['id'], anchor['name']].compact })
      end
      ids
    end

    def anchors(path)
      @anchors[path] ||= begin
        text = File.read(path, encoding: 'UTF-8')
        heading_ids(text) + explicit_anchors(text)
      end
    end

    def unresolved_anchor(path, fragment)
      anchor = URI::DEFAULT_PARSER.unescape(fragment.to_s)
      return if anchor.empty? || anchor.casecmp?('top')

      'missing anchor' if path.match?(/\.mdx?\z/) && !anchors(path).include?(anchor)
    end

    def aliased_target?(path) = Inventory.aliased?(path, @repository, @aliases)

    def unresolved(path, target)
      uri = Audiences.url(target)
      file = URI::DEFAULT_PARSER.unescape(uri.path)
      destination = file.empty? ? path : File.absolute_path(file, File.dirname(path))
      unresolved_destination(destination, uri.fragment)
    end

    def unresolved_destination(destination, fragment)
      return 'missing file' unless @checked_paths.include?(destination)
      return 'symlink target' if aliased_target?(destination)
      return 'missing file' unless File.exist?(destination)

      unresolved_anchor(destination, fragment)
    end

    def broken_relative_links(path)
      Audiences.links(File.read(path, encoding: 'UTF-8'), include_html: false).filter_map do |target|
        next if target.match?(%r{\A(?:[a-z][\w+.-]*:|/)}i) || target.include?('{{')

        problem = unresolved(path, target)
        "#{path.delete_prefix("#{@repository}/")} -> #{target} (#{problem})" if problem
      end
    end

    def broken_emitted_links(path)
      EmittedReferences.targets(File.read(path, encoding: 'UTF-8').scrub, path).filter_map do |page, anchor|
        target = [page, anchor].compact.join('#')
        problem = unresolved_destination(File.absolute_path(page, @repository), anchor)
        "#{path.delete_prefix("#{@repository}/")} -> #{target} (#{problem})" if problem
      end
    end

    def markdown_files
      prefix = Regexp.escape(File.basename(@docs))
      Inventory.files(@repository, %r{\A(?:#{prefix}|skills)/.*\.mdx?\z}i).map { |file| File.join(@repository, file) }
    end

    def emitted_sources
      Inventory.files(@repository, %r{\Askills/}).map { |file| File.join(@repository, file) }
    end
  end
end
