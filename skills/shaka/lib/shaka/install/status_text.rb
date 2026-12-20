# frozen_string_literal: true

module Shaka
  module Install
    # Prints an install status report for a person: the state and next step first, then the inventory.
    module StatusText
      module_function

      def render(report)
        lines = ["Shaka install state: #{report['state']} — #{report['title']}", "Where: #{report['location']}"]
        lines << "Detail: #{report['detail']}" if report['detail']
        lines << (report['next_command'] ? "Next: #{report['next_command']}" : "Decide: #{report['decision']}")
        lines.concat(also_found(report))
        lines.push('', 'Inventory:', *inventory(report['inventory']))
        lines.join("\n")
      end

      def also_found(report)
        others = report['findings'].reject do |item|
          item['id'] == report['state'] && item['location'] == report['location']
        end
        return [] if others.empty?

        ['', 'Also found:', *others.map { |item| "  #{item['id']} #{item['location']}: #{item['detail']}" }]
      end

      def inventory(data)
        lines = data['checkouts'].map { |entry| checkout(entry) } +
                data['links'].map { |link| "  link #{link['path']} -> #{link['target']}" } +
                plugin_inventory(data) +
                data['trials'].map { |path| "  trial #{path}" }
        lines.empty? ? ['  nothing found'] : lines
      end

      def plugin_inventory(data)
        entries = [data['antigravity_plugin'], *data['retired_antigravity_checkouts']].compact
        entries.map { |entry| antigravity_plugin(entry) }
      end

      def antigravity_plugin(entry)
        state = { true => 'enabled', false => 'disabled' }.fetch(entry['enabled'], 'enablement unknown')
        label = entry['retired_checkout'] ? 'retired checkout with plugin.json' : 'antigravity plugin'
        "  #{label} #{entry['path']} (#{entry['version'] || 'version unknown'}, #{state})"
      end

      def checkout(entry)
        source = entry['release'] ? "release #{entry['release']}" : entry['branch']
        "  checkout #{entry['root']} (#{entry['repository']} #{source} #{entry['revision'][0, 7]})"
      end
    end
  end
end
