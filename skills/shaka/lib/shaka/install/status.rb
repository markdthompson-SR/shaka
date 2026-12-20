# frozen_string_literal: true

require 'json'
require_relative 'antigravity_plugin'
require_relative 'locations'
require_relative 'status_inventory'
require_relative 'status_links'
require_relative 'status_healthy'
require_relative 'status_unsupported'
require_relative 'status_text'

module Shaka
  module Install
    # The install command's --status and --json flags.
    module StatusFlags
      private

      def status_options(options)
        options.on('--status', 'Name the installation state and one next step; changes nothing') { @actions << :status }
        options.on('--json', 'With --status, print the report as JSON') { @options[:json] = true }
      end

      def validate_status
        raise ArgumentError, '--json works only with --status' if @options[:json] && @actions != [:status]
      end

      def print_status = Status.new(source: @source, directory: @options[:directory]).print(json: @options[:json])
    end

    # Builds status findings for native Antigravity plugins and retired legacy checkouts.
    module StatusPluginFindings
      module_function

      def findings(inventory, healthy)
        entries = [inventory.antigravity_plugin, *inventory.retired_antigravity_checkouts].compact
        entries.filter_map { |plugin| plugin_issue(plugin, inventory.home, healthy) }
      end

      def plugin_issue(plugin, home, healthy)
        return retired_checkout_plugin(plugin, home) if plugin['retired_checkout']

        native_plugin_issue(plugin, home, healthy)
      end

      def native_plugin_issue(plugin, home, healthy)
        return unsafe_plugin(plugin) if plugin['unsafe']
        return damaged_plugin(plugin) if plugin['error']
        return disabled_plugin(plugin) if plugin['enabled'] == false && healthy.primary.nil?

        duplicate = duplicate_antigravity_skill(plugin, home)
        duplicate_plugin(plugin, duplicate) if plugin['enabled'] == true && duplicate
      end

      def retired_checkout_plugin(plugin, home)
        StatusStates.finding('B12', plugin['path'], retired_checkout_detail(plugin, home),
                             decision: "Move #{plugin['path']} outside ~/#{AntigravityPlugin::PLUGINS_RELATIVE}/, " \
                                       'or delete it after confirming no local work remains, so Antigravity stops ' \
                                       'discovering the retired checkout.')
      end

      def retired_checkout_detail(plugin, home)
        base = "Retired Shaka checkout under ~/#{AntigravityPlugin::PLUGINS_RELATIVE} still contains plugin.json"
        return "#{base}, and Antigravity plugin config could not be read (#{plugin['config_error']})" if
          plugin['config_error']
        return "#{base}, which could not be read (#{plugin['manifest_error']})" if plugin['manifest_error']
        return "#{base} (disabled in Antigravity)" if plugin['enabled'] == false

        duplicate = duplicate_antigravity_skill(plugin, home)
        return "#{base}, so Antigravity loads Shaka twice (retired checkout and #{duplicate})" if duplicate

        "#{base}, so Antigravity still discovers it as a plugin"
      end

      def unsafe_plugin(plugin)
        step = plugin['unsafe_step']
        decision = 'Fix the unsafe plugin permissions.' unless step
        StatusStates.finding('B10', plugin['path'], plugin['error'], command: step, decision:)
      end

      def damaged_plugin(plugin)
        decision = if plugin['config_error'] && plugin['error'] == plugin['config_error']
                     "Fix ~/#{AntigravityPlugin::CONFIG_RELATIVE} so Antigravity can read plugin enablement."
                   else
                     "Reinstall the Antigravity plugin with `#{AntigravityPlugin::REINSTALL_HINT}`."
                   end
        StatusStates.finding('B12', plugin['path'], plugin['error'], decision:)
      end

      def disabled_plugin(plugin)
        source = if plugin['disabled_by'] == 'manifest'
                   "~/#{AntigravityPlugin::RELATIVE}/plugin.json"
                 else
                   "~/#{AntigravityPlugin::CONFIG_RELATIVE}"
                 end
        StatusStates.finding('B12', plugin['path'],
                             "Antigravity plugin is installed but disabled in #{source}",
                             command: 'agy plugin enable shaka')
      end

      def duplicate_plugin(plugin, shared)
        StatusStates.finding('B12', plugin['path'],
                             "Antigravity loads Shaka twice (native plugin and #{shared})",
                             decision: 'Run `agy plugin disable shaka` or `agy plugin uninstall shaka` to keep ' \
                                       'the checkout, or remove the duplicate skill to use only the plugin.')
      end

      def duplicate_antigravity_skill(plugin, home)
        AntigravityPluginDiscovery.duplicate_personal_skill(plugin['path'], home:, allowed: Package::ALLOWED)
      end

      private_class_method :plugin_issue, :native_plugin_issue, :retired_checkout_plugin, :retired_checkout_detail,
                           :unsafe_plugin, :damaged_plugin, :disabled_plugin, :duplicate_plugin,
                           :duplicate_antigravity_skill
    end

    # Names the installation state with one next step. Read-only and offline: it never fetches,
    # creates a directory, or rewrites a record or link.
    class Status
      def initialize(source:, directory: nil, home: Dir.home)
        @inventory = StatusInventory.new(source:, directory:, home:)
        @healthy = StatusHealthy.new(@inventory)
      end

      def call
        findings = problems
        chosen = first_problem(findings) || @healthy.finding
        title, severity = StatusStates::STATES.fetch(chosen['id'])
        { 'schema_version' => 1, 'state' => chosen['id'], 'title' => title, 'severity' => severity,
          **chosen.slice('location', 'detail', 'next_command', 'decision'),
          'variants' => @healthy.variants, 'findings' => findings.map { |item| item.except('rank') },
          'inventory' => inventory }
      end

      def render(report = call) = StatusText.render(report)

      def print(json: false)
        report = call
        puts json ? JSON.pretty_generate(report) : render(report)
      end

      private

      def first_problem(findings)
        ranked = findings.group_by { |item| item['rank'] || item['id'] }
        StatusStates::PROBLEMS.lazy.filter_map { |id| ranked[id]&.first }.first
      end

      def problems
        findings = base_problems + StatusPluginFindings.findings(@inventory, @healthy) + [@healthy.unregistered_helper]
        findings.compact.uniq { |item| [item['id'], item['location']] }
      end

      def base_problems
        @inventory.checkouts.values.flat_map(&:findings) + StatusLinks.new(@inventory).findings +
          StatusUnsupported.new(@inventory).findings
      end

      def inventory
        data = { 'checkouts' => @inventory.checkouts.values.map { |checkout| checkout_entry(checkout) },
                 'unreadable_records' => @inventory.unreadable.keys,
                 'links' => @inventory.links.map { |link| link_entry(link) },
                 'trials' => @inventory.trials }
        add_plugin_inventory(data)
        data
      end

      def add_plugin_inventory(data)
        plugin = @inventory.antigravity_plugin
        data['antigravity_plugin'] = plugin_inventory_entry(plugin) if plugin
        retired = @inventory.retired_antigravity_checkouts
        data['retired_antigravity_checkouts'] = retired.map { |entry| plugin_inventory_entry(entry) } if retired.any?
      end

      def plugin_inventory_entry(plugin)
        plugin.slice('path', 'version', 'enabled', 'retired_checkout', 'config_error', 'error').compact
      end

      def link_entry(link) = link.slice('path', 'target').merge('owner' => @inventory.owner(link))

      def checkout_entry(checkout)
        { 'root' => checkout.root, 'repository' => StatusStates.redact(checkout.record['repository']),
          **checkout.record.slice('branch', 'release', 'revision'),
          'targets' => checkout.record['targets'] }
      end
    end
  end
end
