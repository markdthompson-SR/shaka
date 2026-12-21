# frozen_string_literal: true

require 'json'
require_relative '../executable_file'
require_relative 'locations'

module Shaka
  module Install
    # Scans ~/.gemini/config/plugins entries for enabled Antigravity plugin skill folders.
    module AntigravityPluginScan
      module_function

      def enabled_skill_folders(home:)
        unread = []
        root = AntigravityPluginDiscovery.plugins_dir(home:)
        return [[], unread] unless path_present?(root)

        config = AntigravityPluginDiscovery.read_plugins_config(home:)
        [entries(root, home:, unread:).filter_map { |dir| plugin_skills(dir, config:, home:, unread:) }, unread]
      rescue JSON::ParserError, SystemCallError, TypeError, NoMethodError => e
        unread << "Antigravity plugin skills not read: #{first_line(e.message)}"
        [[], unread]
      end

      def plugin_skills(plugin_dir, config:, home:, unread:)
        return unless plugin_directory?(plugin_dir, home:, unread:)

        name = File.basename(plugin_dir)
        return unless plugin_enabled?(plugin_dir, name:, config:, home:)

        skills_dir = File.join(plugin_dir, 'skills')
        [name, skills_dir] if skill_folder_present?(skills_dir, home:, unread:)
      rescue JSON::ParserError, SystemCallError, TypeError, NoMethodError => e
        unread << "#{name} plugin skills not read: #{first_line(e.message)}"
        nil
      end

      def plugin_enabled?(plugin_dir, name:, config:, home:)
        manifest = AntigravityPluginDiscovery.read_manifest(plugin_dir, home:)
        return false unless manifest

        override = AntigravityPluginDiscovery.config_override(name, config)
        AntigravityPluginDiscovery.enablement_for(override, manifest)['enabled']
      end

      def entries(folder, home:, unread:)
        Dir.children(folder).reject { |name| name.start_with?('.') }.sort.map { |name| File.join(folder, name) }
      rescue SystemCallError => e
        unread << "#{AntigravityPluginDiscovery.shown(folder, home:)} not read: #{first_line(e.message)}"
        []
      end

      def path_present?(path)
        File.lstat(path)
        true
      rescue Errno::ENOENT
        false
      end

      def plugin_directory?(path, home:, unread:)
        File.stat(path).directory?
      rescue Errno::ENOENT, Errno::ENOTDIR, Errno::ELOOP => e
        unread << "#{AntigravityPluginDiscovery.shown(path, home:)} not read: #{first_line(e.message)}" if
          File.symlink?(path)
        false
      rescue SystemCallError => e
        unread << "#{AntigravityPluginDiscovery.shown(path, home:)} not read: #{first_line(e.message)}"
        false
      end

      def skill_folder_present?(path, home:, unread:)
        stat = File.lstat(path)
        return true if stat.directory? || (stat.symlink? && File.stat(path).directory?)

        unread << "#{AntigravityPluginDiscovery.shown(path, home:)} not read: not a directory"
        false
      rescue Errno::ENOENT, Errno::ENOTDIR, Errno::ELOOP
        !stat.nil?
      end

      def first_line(text) = text.to_s.lines.first.to_s.strip

      private_class_method :plugin_skills, :plugin_enabled?, :entries, :path_present?, :plugin_directory?,
                           :skill_folder_present?, :first_line
    end

    # Shared Antigravity host plugin discovery: reads ~/.gemini/config/config.json, plugin.json
    # manifests, enablement state, and discovered skill folders for Doctor and Install.
    module AntigravityPluginDiscovery
      CONFIG_RELATIVE = File.join('.gemini', 'config', 'config.json')
      PLUGINS_RELATIVE = File.join('.gemini', 'config', 'plugins')
      SKILLS_RELATIVE = File.join('.gemini', 'config', 'skills')
      AGENTS_SKILLS_RELATIVE = Locations::HOSTS.fetch('antigravity')
      PERSONAL_SKILL_FOLDERS = [SKILLS_RELATIVE, AGENTS_SKILLS_RELATIVE].freeze
      MISSING = Object.new.freeze
      # NONBLOCK keeps a named pipe from stalling reads. On Windows Ruby gives it WRONLY's value, 1,
      # so opening with NONBLOCK would open for writing only and raise IOError.
      READ_FLAGS = File::RDONLY | (ExecutableFile.windows? ? 0 : File::NONBLOCK)

      module_function

      def config_path(home: Dir.home) = File.join(home, CONFIG_RELATIVE)
      def plugins_dir(home: Dir.home) = File.join(home, PLUGINS_RELATIVE)
      def personal_skill_paths(home: Dir.home) = PERSONAL_SKILL_FOLDERS.map { |rel| File.join(home, rel) }
      def shown(path, home: Dir.home) = path.start_with?("#{home}/") ? "~#{path.delete_prefix(home)}" : path

      def manifest_present?(plugin_dir)
        path = File.join(plugin_dir, 'plugin.json')
        File.exist?(path) || File.symlink?(path)
      end

      def enabled_skill_folders(home: Dir.home) = AntigravityPluginScan.enabled_skill_folders(home:)

      def read_plugins_config(home: Dir.home)
        path = config_path(home:)
        raw = read_json(path, label: shown(path, home:), optional: true, reject_dangling: true)
        return {} if raw.equal?(MISSING)

        root = require_object(raw, CONFIG_RELATIVE)
        return {} unless root.key?('plugins')

        require_object(root['plugins'], 'plugins')
      end

      def config_override(name, plugins_config)
        return nil unless plugins_config.key?(name)

        entry = require_object(plugins_config[name], "plugins.#{name}")
        return nil unless entry.key?('enabled')

        require_boolean(entry['enabled'], "plugins.#{name}.enabled")
      end

      # Follows regular-file symlinks via nonblocking open and accepts any JSON object plugin.json
      # with optional boolean disabled (offline verify! still refuses symlinks and checks SemVer).
      def read_manifest(plugin_dir, home: Dir.home)
        path = File.join(plugin_dir, 'plugin.json')
        label = shown(path, home:)
        raw = read_json(path, label:, optional: true, reject_dangling: true)
        return nil if raw.equal?(MISSING)

        data = require_object(raw, label)
        require_boolean(data['disabled'], 'disabled') if data.key?('disabled')
        data
      end

      def enablement_for(override, manifest)
        disabled = manifest.key?('disabled') ? require_boolean(manifest['disabled'], 'disabled') : false
        return { 'enabled' => override, 'disabled_by' => (override ? nil : 'config') } unless override.nil?

        { 'enabled' => !disabled, 'disabled_by' => (disabled ? 'manifest' : nil) }
      end

      def plugin_state(plugin_dir, name:, home: Dir.home, manifest: nil)
        override = config_override(name, read_plugins_config(home:))
        host_manifest, manifest_error = resolve_host_manifest(plugin_dir, home:, manifest:)
        return state_result(nil, manifest_error:) unless host_manifest

        enablement = enablement_for(override, host_manifest)
        state_result(enablement['enabled'], enablement['disabled_by'], manifest: host_manifest)
      rescue JSON::ParserError, SystemCallError, TypeError, ArgumentError => e
        state_result(nil, nil, "Antigravity plugin config could not be read: #{e.message.lines.first.to_s.strip}")
      end

      def discovered_skills(plugin_dir, allowed: nil)
        skills_dir = File.join(plugin_dir, 'skills')
        return [] unless File.directory?(skills_dir)

        candidates = allowed || Dir.children(skills_dir).reject { |name| name.start_with?('.') }.sort
        candidates.select { |name| File.file?(File.join(skills_dir, name, 'SKILL.md')) }
      rescue SystemCallError
        []
      end

      def duplicate_personal_skill(plugin_dir, home: Dir.home, allowed: nil)
        skills = discovered_skills(plugin_dir, allowed:)
        return nil if skills.empty?

        [AGENTS_SKILLS_RELATIVE, SKILLS_RELATIVE].each do |folder|
          match = skills.find { |name| File.file?(File.join(home, folder, name, 'SKILL.md')) }
          return File.join('~', folder, match) if match
        end
        nil
      end

      def resolve_host_manifest(plugin_dir, home:, manifest:)
        return [manifest, nil] if manifest

        [read_manifest(plugin_dir, home:), nil]
      rescue JSON::ParserError, SystemCallError, TypeError => e
        [nil, e.message.lines.first.to_s.strip]
      end

      def state_result(enabled, disabled_by = nil, error = nil, manifest_error: nil, manifest: nil)
        { 'enabled' => enabled, 'disabled_by' => disabled_by, 'error' => error,
          'manifest_error' => manifest_error, 'manifest' => manifest }
      end

      def read_json(path, label:, optional: false, reject_dangling: false)
        File.open(path, READ_FLAGS) do |io|
          raise TypeError, "#{label} is not a regular file" unless io.stat.file?

          JSON.parse(io.read.force_encoding('UTF-8'))
        end
      rescue Errno::ENOENT
        raise if !optional || (reject_dangling && File.symlink?(path))

        MISSING
      rescue JSON::ParserError
        raise JSON::ParserError, "#{label} is not valid JSON"
      end

      def require_object(value, label)
        value.is_a?(Hash) ? value : raise(TypeError, "#{label} is not a JSON object")
      end

      def require_boolean(value, label)
        [true, false].include?(value) ? value : raise(TypeError, "#{label} is not a boolean")
      end

      private_class_method :resolve_host_manifest, :state_result, :read_json, :require_object, :require_boolean
    end
  end
end
