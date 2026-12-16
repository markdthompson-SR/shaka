# frozen_string_literal: true

require 'yaml'
require_relative '../error'
require_relative '../install/directory_safety'

module Shaka
  class Help
    # Loads the packaged topic catalog and resolves topic IDs, aliases, and local installed docs.
    class Catalog
      include Install::DirectorySafety

      PATH = File.expand_path('../../../config/help-topics.yml', __dir__)
      SOURCE_ROOT = File.expand_path('../../../../..', __dir__)
      DOCS_PREFIX = 'https://github.com/shakacode/shaka/blob/main/'
      CHECKOUT_MARKERS = ['shaka.gemspec', 'docs/sidebars.json', 'skills/shaka/SKILL.md'].freeze

      def self.load(path: PATH, source_root: SOURCE_ROOT)
        data = YAML.safe_load_file(path)
        groups, topics = extract_collections!(data, path)
        new(groups:, topics:, source_root:)
      rescue Psych::SyntaxError, KeyError, SystemCallError => e
        raise Shaka::Error, "Could not load help catalog (#{path}): #{e.message}"
      end

      def self.extract_collections!(data, path)
        raise Shaka::Error, "Invalid help catalog: #{path}" unless data.is_a?(Hash)

        groups = data.fetch('groups')
        topics = data.fetch('topics')
        unless valid_hashes?(groups) && valid_hashes?(topics)
          raise Shaka::Error, "Invalid help catalog collections: #{path}"
        end

        [groups, topics]
      end

      def self.valid_hashes?(list)
        list.is_a?(Array) && list.all?(Hash)
      end

      attr_reader :groups, :topics

      def initialize(groups:, topics:, source_root: SOURCE_ROOT)
        @groups = groups
        @source_root = source_root
        @topics = topics.map { |topic| enrich(topic) }
      end

      def find(name)
        key = name.to_s.strip.downcase
        @topics.find { |topic| topic['id'] == key || topic['aliases'].include?(key) }
      end

      def topics_for(group_id)
        @topics.select { |topic| topic['group'] == group_id }
      end

      def to_h
        { 'groups' => @groups, 'topics' => @topics }
      end

      private

      def enrich(topic)
        doc, anchor = parse_doc(topic.fetch('url'))
        topic.merge('aliases' => Array(topic['aliases']).map(&:downcase),
                    'doc' => doc,
                    'anchor' => anchor,
                    'local_doc' => local_doc(doc))
      end

      def parse_doc(url)
        url.delete_prefix(DOCS_PREFIX).split('#', 2)
      end

      def local_doc(doc)
        return unless doc.start_with?('docs/')

        root_real = real_directory(@source_root)
        return unless root_real && shaka_checkout?(root_real)

        resolved = resolved_in_root(root_real, doc)
        resolved if resolved && safe_local_doc?(root_real, doc, resolved)
      end

      def safe_local_doc?(root_real, doc, resolved)
        return false unless resolved == File.join(root_real, doc)

        entry = File.lstat(resolved)
        return false unless entry.file? && trusted_owner?(entry) && !entry.mode.anybits?(0o022)

        verify_safe_directory(File.dirname(resolved), 'Local guide directory')
        true
      rescue ArgumentError, SystemCallError
        false
      end

      def real_directory(dir)
        path = File.realpath(dir)
        path if File.directory?(path)
      rescue SystemCallError
        nil
      end

      def shaka_checkout?(root_real)
        CHECKOUT_MARKERS.all? { |rel| regular_in_root?(root_real, rel) }
      end

      def regular_in_root?(root_real, relative)
        candidate = File.join(root_real, relative)
        !File.symlink?(candidate) && !resolved_in_root(root_real, relative).nil?
      end

      def resolved_in_root(root_real, relative)
        resolved = File.realpath(File.join(root_real, relative))
        prefix = root_real.end_with?('/') ? root_real : "#{root_real}/"
        resolved if resolved.start_with?(prefix) && File.file?(resolved)
      rescue SystemCallError
        nil
      end
    end
  end
end
