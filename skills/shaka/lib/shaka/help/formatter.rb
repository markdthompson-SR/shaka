# frozen_string_literal: true

module Shaka
  class Help
    # Renders human-readable help overviews and topic cards.
    module Formatter
      module_function

      HOST_LINE = 'In Codex use $shaka; in Antigravity, Claude Code, Cursor, OpenCode, or Copilot use /shaka.'

      def overview(catalog)
        lines = [
          'Shaka help — browse topics, example prompts, and guides.',
          HOST_LINE
        ]
        catalog.groups.each { |group| lines.concat(group_lines(catalog, group)) }
        lines.concat(footer_lines)
        "#{lines.join("\n")}\n"
      end

      def topic(entry)
        lines = ["#{entry.fetch('title')} (#{entry.fetch('id')})", entry.fetch('summary'), '', HOST_LINE, '',
                 'Example prompts:']
        entry.fetch('prompts').each { |prompt| lines << "  #{prompt}" }
        lines << ''
        lines << "Guide: #{entry.fetch('url')}"
        lines << "Local guide: #{local_guide(entry)}" if entry['local_doc']
        "#{lines.join("\n")}\n"
      end

      def local_guide(entry)
        entry['anchor'] ? "#{entry['local_doc']}##{entry['anchor']}" : entry['local_doc']
      end

      def group_lines(catalog, group)
        entries = catalog.topics_for(group.fetch('id')).map do |item|
          format('  %<id>-15s %<summary>s', id: item.fetch('id'), summary: item.fetch('summary'))
        end
        ['', "#{group.fetch('title')}:", *entries]
      end

      def footer_lines
        [
          '',
          'To open a topic, add its name after help. For example, add: merging',
          'To run a different command, replace the word help. Read its guide before using a flag.'
        ]
      end
    end
  end
end
