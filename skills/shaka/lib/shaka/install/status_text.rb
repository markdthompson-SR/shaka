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

        retired = retired_paths(report['inventory'])
        ['', 'Also found:', *others.map { |item| also_found_line(item, retired) }]
      end

      def also_found_line(item, retired)
        line = "  #{item['id']} #{item['location']}: #{item['detail']}"
        return line unless retired.include?(item['location']) && item['decision']

        "#{line}. #{item['decision']}"
      end

      def retired_paths(inventory)
        entries = [inventory['antigravity_plugin'], *inventory['retired_antigravity_checkouts']].compact
        entries.select { |entry| entry['retired_checkout'] }.map { |entry| entry['path'] }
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
