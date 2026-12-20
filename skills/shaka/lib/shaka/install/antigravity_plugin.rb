# frozen_string_literal: true

require 'json'
require_relative 'antigravity_plugin_discovery'
require_relative 'checkout'
require_relative 'locations'
require_relative 'settings_location'

module Shaka
  module Install
    # SemVer 2.0, which also rejects the gem spelling of a prerelease, such as 1.0.0.rc.1.
    module SemanticVersion
      NUMBER = /(?:0|[1-9]\d*)/
      PRERELEASE = /(?:#{NUMBER}|\d*[A-Za-z-][0-9A-Za-z-]*)/
      BUILD = /[0-9A-Za-z-]+/
      PATTERN = /\A#{NUMBER}(?:\.#{NUMBER}){2}(?:-#{PRERELEASE}(?:\.#{PRERELEASE})*)?(?:\+#{BUILD}(?:\.#{BUILD})*)?\z/
    end

    # Formats post-install coexistence notes for native Antigravity plugins and retired legacy checkouts.
    module AntigravityCoexistence
      RELATIVE = File.join(AntigravityPluginDiscovery::PLUGINS_RELATIVE, 'shaka')
      CONFIG_RELATIVE = AntigravityPluginDiscovery::CONFIG_RELATIVE
      COEXISTENCE = {
        missing_manifest: "Note: ~/#{RELATIVE} exists, but its plugin manifest is missing or invalid; " \
                          'run `shaka install --status` to inspect it.',
        missing_skill: "Note: ~/#{RELATIVE} exists, but skills/shaka/SKILL.md is missing; " \
                       'run `shaka install --status` to inspect it.',
        disabled: "Note: native Antigravity plugin is installed at ~/#{RELATIVE} (disabled). " \
                  'Run `agy plugin uninstall shaka` if you no longer need it.',
        enabled: "Note: native Antigravity plugin is also enabled at ~/#{RELATIVE}, " \
                 'so Antigravity loads Shaka twice. Run `agy plugin disable shaka` or ' \
                 '`agy plugin uninstall shaka` to keep one installation.'
      }.freeze

      module_function

      def note(home: Dir.home)
        return native_note(home:) if AntigravityPlugin.present?(home:)

        retired = retired_target(home:)
        retired_note(retired, home:) if retired
      end

      def native_note(home:)
        state = AntigravityPlugin.config_state(home:)
        return unknown_native(state['error']) if state['error']
        return COEXISTENCE[:missing_manifest] if state['enabled'].nil?
        return COEXISTENCE[:disabled] unless state['enabled']
        return COEXISTENCE[:missing_skill] if discovered_shaka(AntigravityPlugin.path(home:)).empty?

        COEXISTENCE[:enabled]
      end

      def retired_note(root, home:)
        shown = AntigravityPluginDiscovery.shown(root, home:)
        state = AntigravityPluginDiscovery.plugin_state(root, name: File.basename(root), home:)
        return retired_error_note(shown, state['error']) if state['error']
        return retired_unreadable_note(shown) if state['enabled'].nil?
        return retired_disabled_note(shown) unless state['enabled']

        retired_enabled_note(root, shown)
      end

      def retired_unreadable_note(shown)
        "Note: retired checkout at #{shown} still contains an unreadable plugin.json; delete or move #{shown}."
      end

      def retired_disabled_note(shown)
        "Note: retired checkout at #{shown} still contains plugin.json (disabled). " \
          "Delete or move #{shown} if you no longer need it."
      end

      def retired_error_note(shown, error)
        "Note: retired checkout at #{shown} still contains plugin.json, and its Antigravity enabled state " \
          "could not be read (#{error}). Delete or move #{shown}."
      end

      def retired_enabled_note(root, shown)
        if discovered_shaka(root).any?
          return "Note: retired checkout at #{shown} still contains plugin.json, so Antigravity loads Shaka twice. " \
                 "Delete or move #{shown}."
        end

        "Note: retired checkout at #{shown} still contains plugin.json; delete or move #{shown}."
      end

      def retired_target(home:)
        canonical = AntigravityPlugin.path(home:)
        return canonical if AntigravityPlugin.retired_legacy_checkout_with_manifest?(canonical)

        AntigravityPlugin.retired_plugin_checkout_paths(home:, exclude_canonical: true).first
      end

      def discovered_shaka(root)
        AntigravityPluginDiscovery.discovered_skills(root, allowed: [AntigravityPlugin::NAME])
      end

      def unknown_native(error)
        "Note: native Antigravity plugin is installed at ~/#{RELATIVE}, and its enabled state could not be read " \
          "(#{error}). Fix ~/#{CONFIG_RELATIVE} or run `agy plugin disable shaka`."
      end

      private_class_method :native_note, :retired_note, :retired_unreadable_note, :retired_disabled_note,
                           :retired_error_note, :retired_enabled_note, :retired_target, :discovered_shaka,
                           :unknown_native
    end

    # Distinguishes active and retired legacy bin/install checkouts under ~/.gemini/config/plugins.
    module AntigravityLegacyCheckout
      module_function

      def active?(target) = checkout_with_records?(target, [File.join(target, '.git', Locations::RECORD)])

      def retired?(target)
        !active?(target) && checkout_with_records?(target, retired_record_paths(target))
      end

      def legacy?(target) = active?(target) || retired?(target)

      def retired_with_manifest?(target)
        retired?(target) && AntigravityPluginDiscovery.manifest_present?(target)
      end

      def retired_paths(home: Dir.home, exclude_canonical: false)
        root = AntigravityPluginDiscovery.plugins_dir(home:)
        return [] unless File.directory?(root)

        names = Dir.children(root).reject { |name| skip_name?(name, exclude_canonical) }.sort
        names.map { |name| File.join(root, name) }.select { |path| retired_with_manifest?(path) }
      rescue SystemCallError
        []
      end

      def skip_name?(name, exclude_canonical)
        name.start_with?('.') || (exclude_canonical && name == AntigravityPlugin::NAME)
      end

      def checkout_with_records?(target, record_paths)
        return false if record_paths.empty? || File.symlink?(target) || !File.directory?(File.join(target, '.git'))

        real_target = File.realpath(target)
        record_paths.any? { |record_path| checkout_record_for?(record_path, real_target) }
      rescue SystemCallError
        false
      end

      def retired_record_paths(target)
        git_dir = File.join(target, '.git')
        return [] unless File.directory?(git_dir)

        Dir.children(git_dir)
           .select { |name| name.start_with?(Locations::RETIRED) && name.end_with?('.json') }
           .sort
           .map { |name| File.join(git_dir, name) }
      rescue SystemCallError
        []
      end

      def checkout_record_for?(record_path, real_target)
        return false unless File.file?(record_path) && !File.symlink?(record_path)

        record = JSON.parse(File.read(record_path, encoding: 'UTF-8'))
        Checkout.new(real_target).valid_record?(record)
      rescue JSON::ParserError, SystemCallError, ArgumentError
        false
      end

      private_class_method :skip_name?, :checkout_with_records?, :retired_record_paths, :checkout_record_for?
    end

    # Identifies and inspects a native Antigravity plugin installation under ~/.gemini/config/plugins/shaka.
    module AntigravityPlugin
      NAME = 'shaka'
      PLUGINS_RELATIVE = AntigravityPluginDiscovery::PLUGINS_RELATIVE
      RELATIVE = File.join(PLUGINS_RELATIVE, NAME)
      CONFIG_RELATIVE = AntigravityPluginDiscovery::CONFIG_RELATIVE
      UPDATE_HINT = 'agy plugin install https://github.com/shakacode/shaka'
      UPDATE_GUIDANCE = "For an official GitHub install, run `#{UPDATE_HINT}`. " \
                        'For other sources, repeat the original install command'.freeze
      REINSTALL_HINT = "agy plugin uninstall shaka && #{UPDATE_HINT}".freeze
      VERSION_PATTERN = SemanticVersion::PATTERN
      CHAIN = ['.gemini', '.gemini/config', PLUGINS_RELATIVE, RELATIVE].freeze

      module_function

      def plugins_dir(home: Dir.home) = AntigravityPluginDiscovery.plugins_dir(home:)
      def path(home: Dir.home) = File.join(home, RELATIVE)
      def config_path(home: Dir.home) = AntigravityPluginDiscovery.config_path(home:)

      def config_state(home: Dir.home, manifest: nil)
        AntigravityPluginDiscovery.plugin_state(path(home:), name: NAME, home:, manifest:)
      end

      def coexistence_note(home: Dir.home) = AntigravityCoexistence.note(home:)

      def inside_plugins_dir?(candidate, home: Dir.home)
        target = plugins_dir(home:)
        [File.expand_path(candidate), SettingsLocation.resolved(candidate)].any? do |item|
          [target, SettingsLocation.resolved(target)].any? { |root| item == root || item.start_with?("#{root}/") }
        end
      end

      # Compares only against the unlinked canonical plugin path so a symlink at plugins/shaka pointing
      # to a real checkout cannot hijack that checkout's maintenance commands.
      def canonical_path?(candidate, home: Dir.home)
        resolved = File.join(SettingsLocation.resolved(plugins_dir(home:)), NAME)
        [File.expand_path(path(home:)), resolved].include?(File.expand_path(candidate))
      end

      def unlinked_chain?(home: Dir.home)
        CHAIN.all? { |rel| !File.symlink?(p = File.join(home, rel)) && File.directory?(p) }
      end

      def canonical_root?(root, home: Dir.home)
        unlinked_chain?(home:) && File.realpath(root) == File.realpath(path(home:)) && !legacy_checkout?(root)
      rescue SystemCallError
        false
      end

      def present?(home: Dir.home)
        target = path(home:)
        (File.exist?(target) || File.symlink?(target)) && !legacy_checkout?(target)
      end

      def legacy_checkout?(target) = AntigravityLegacyCheckout.legacy?(target)
      def active_legacy_checkout?(target) = AntigravityLegacyCheckout.active?(target)
      def retired_legacy_checkout?(target) = AntigravityLegacyCheckout.retired?(target)
      def retired_legacy_checkout_with_manifest?(target) = AntigravityLegacyCheckout.retired_with_manifest?(target)

      def retired_plugin_checkout_paths(home: Dir.home, exclude_canonical: false)
        AntigravityLegacyCheckout.retired_paths(home:, exclude_canonical:)
      end

      def read_manifest(root)
        manifest_path = File.join(root, 'plugin.json')
        raise ArgumentError, "plugin.json is a symbolic link: #{manifest_path}" if File.symlink?(manifest_path)
        raise ArgumentError, "Missing plugin manifest: #{manifest_path}" unless File.file?(manifest_path)

        parse_manifest(File.read(manifest_path, encoding: 'UTF-8'))
      rescue JSON::ParserError => e
        raise ArgumentError, "plugin.json is not valid JSON: #{e.message.lines.first.to_s.strip}"
      end

      def parse_manifest(text)
        data = JSON.parse(text)
        raise ArgumentError, 'plugin.json must be a JSON object' unless data.is_a?(Hash)
        raise ArgumentError, "plugin.json name must be #{NAME}" unless data['name'] == NAME
        unless data['version'].is_a?(String) && data['version'].match?(VERSION_PATTERN)
          raise ArgumentError, 'plugin.json version is missing or invalid'
        end
        raise ArgumentError, 'plugin.json disabled must be boolean' if
          data.key?('disabled') && ![true, false].include?(data['disabled'])

        data
      end

      private_class_method :parse_manifest
    end
  end
end
