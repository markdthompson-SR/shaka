# frozen_string_literal: true

require 'json'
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

    # Parses ~/.gemini/config/config.json and manifest enablement for the native Antigravity plugin.
    module AntigravityPluginConfig
      READ_FLAGS = File::RDONLY | (File.const_defined?(:NONBLOCK) ? File::NONBLOCK : 0)

      module_function

      def state(home:, manifest: nil)
        override = config_override(home:)
        host_manifest = manifest || safe_host_manifest(AntigravityPlugin.path(home:))
        return result(nil) unless host_manifest
        return result(override, override ? nil : 'config') unless override.nil?

        manifest_state(host_manifest)
      rescue JSON::ParserError
        result(nil, nil, 'Antigravity plugin config could not be read: invalid JSON')
      rescue SystemCallError, ArgumentError => e
        result(nil, nil, "Antigravity plugin config could not be read: #{e.message.lines.first.to_s.strip}")
      end

      def manifest_state(manifest)
        disabled = manifest['disabled'] == true
        result(!disabled, disabled ? 'manifest' : nil)
      end

      def result(enabled, disabled_by = nil, error = nil)
        { 'enabled' => enabled, 'disabled_by' => disabled_by, 'error' => error }
      end

      def config_override(home:)
        file = AntigravityPlugin.config_path(home:)
        parse_config(read_regular_json(file))
      rescue Errno::ENOENT
        raise if File.symlink?(file)

        nil
      end

      def read_regular_json(path)
        File.open(path, READ_FLAGS) do |io|
          raise ArgumentError, "#{path} is not a regular file" unless io.stat.file?

          JSON.parse(io.read.force_encoding('UTF-8'))
        end
      end

      def parse_config(data)
        raise ArgumentError, 'config.json must be a JSON object' unless data.is_a?(Hash)
        return nil unless data.key?('plugins')

        plugins = data['plugins']
        raise ArgumentError, 'config.json plugins must be a JSON object' unless plugins.is_a?(Hash)

        parse_plugin_entry(plugins[AntigravityPlugin::NAME]) if plugins.key?(AntigravityPlugin::NAME)
      end

      def parse_plugin_entry(entry)
        name = AntigravityPlugin::NAME
        raise ArgumentError, "config.json plugins.#{name} must be a JSON object" unless entry.is_a?(Hash)
        return nil unless entry.key?('enabled')

        enabled = entry['enabled']
        return enabled if [true, false].include?(enabled)

        raise ArgumentError, "config.json plugins.#{name}.enabled must be boolean"
      end

      # Matches Doctor::AntigravityPlugins: follows regular-file symlinks via nonblocking open and accepts
      # any JSON object plugin.json with optional boolean disabled (offline verify! still refuses symlinks).
      def safe_host_manifest(root)
        data = read_regular_json(File.join(root, 'plugin.json'))
        return nil unless data.is_a?(Hash)
        return nil if data.key?('disabled') && ![true, false].include?(data['disabled'])

        data
      rescue JSON::ParserError, SystemCallError, ArgumentError
        nil
      end

      private_class_method :manifest_state, :result, :config_override, :read_regular_json, :parse_config,
                           :parse_plugin_entry, :safe_host_manifest
    end

    # Identifies and inspects a native Antigravity plugin installation under ~/.gemini/config/plugins/shaka.
    module AntigravityPlugin
      NAME = 'shaka'
      PLUGINS_RELATIVE = '.gemini/config/plugins'
      RELATIVE = '.gemini/config/plugins/shaka'
      CONFIG_RELATIVE = '.gemini/config/config.json'
      UPDATE_HINT = 'agy plugin install https://github.com/shakacode/shaka'
      UPDATE_GUIDANCE = "For an official GitHub install, run `#{UPDATE_HINT}`. " \
                        'For other sources, repeat the original install command'.freeze
      REINSTALL_HINT = "agy plugin uninstall shaka && #{UPDATE_HINT}".freeze
      VERSION_PATTERN = SemanticVersion::PATTERN
      CHAIN = ['.gemini', '.gemini/config', PLUGINS_RELATIVE, RELATIVE].freeze

      module_function

      def plugins_dir(home: Dir.home) = File.join(home, PLUGINS_RELATIVE)
      def path(home: Dir.home) = File.join(home, RELATIVE)
      def config_path(home: Dir.home) = File.join(home, CONFIG_RELATIVE)
      def config_state(home: Dir.home, manifest: nil) = AntigravityPluginConfig.state(home:, manifest:)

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

      # True when target is a pre-existing bin/install checkout (active or retired after --take-over)
      # registered directly at target, not a copied .git record inside an agy plugin bundle.
      def legacy_checkout?(target)
        return false if File.symlink?(target) || !File.directory?(File.join(target, '.git'))

        real_target = File.realpath(target)
        legacy_record_paths(target).any? { |record_path| checkout_record_for?(record_path, real_target) }
      rescue SystemCallError
        false
      end

      def legacy_record_paths(target)
        git_dir = File.join(target, '.git')
        retired = Dir.children(git_dir).select { |n| n.start_with?(Locations::RETIRED) && n.end_with?('.json') }.sort
        ([Locations::RECORD] + retired).map { |name| File.join(git_dir, name) }
      end

      def checkout_record_for?(record_path, real_target)
        return false unless File.file?(record_path) && !File.symlink?(record_path)

        record = JSON.parse(File.read(record_path, encoding: 'UTF-8'))
        Checkout.new(real_target).valid_record?(record)
      rescue JSON::ParserError, SystemCallError, ArgumentError
        false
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

      def coexistence_note(home: Dir.home)
        return unless present?(home:)

        state = config_state(home:)
        return unknown_coexistence(state['error']) if state['error']
        return COEXISTENCE[:missing_manifest] if state['enabled'].nil?
        return COEXISTENCE[:disabled] unless state['enabled']
        return COEXISTENCE[:missing_skill] unless File.file?(File.join(path(home:), 'skills/shaka/SKILL.md'))

        COEXISTENCE[:enabled]
      end

      def unknown_coexistence(error)
        "Note: native Antigravity plugin is installed at ~/#{RELATIVE}, and its enabled state could not be read " \
          "(#{error}). Fix ~/#{CONFIG_RELATIVE} or run `agy plugin disable shaka`."
      end

      private_class_method :parse_manifest, :legacy_record_paths, :checkout_record_for?, :unknown_coexistence
    end
  end
end
