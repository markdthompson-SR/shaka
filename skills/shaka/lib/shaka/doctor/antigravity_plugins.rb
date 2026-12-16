# frozen_string_literal: true

require_relative '../install/locations'

module Shaka
  class Doctor
    # Antigravity global skill folders and enabled plugins under ~/.gemini/config/plugins.
    module AntigravityPlugins
      ANTIGRAVITY_CONFIG = File.join('.gemini', 'config', 'config.json')
      ANTIGRAVITY_PLUGINS = File.join('.gemini', 'config', 'plugins')
      ANTIGRAVITY_SKILLS = File.join('.gemini', 'config', 'skills')
      ANTIGRAVITY_AGENTS_SKILLS = Install::Locations::HOSTS.fetch('antigravity')
      ANTIGRAVITY_FOLDERS = [ANTIGRAVITY_SKILLS, ANTIGRAVITY_AGENTS_SKILLS].freeze

      private

      def antigravity_duplicates(plugin_folders)
        sources = personal_antigravity_skills
        plugin_folders.each { |name, folder| add_skills(sources, folder, "#{name} plugin") }
        sources.select { |_name, where| where.length > 1 }
      end

      # Links across the two personal Antigravity folders that target one folder are one skill.
      def personal_antigravity_skills
        by_target = Hash.new { |hash, key| hash[key] = {} }
        ANTIGRAVITY_FOLDERS.each { |relative| add_personal_antigravity_skills(by_target, File.join(@home, relative)) }
        sources = Hash.new { |hash, key| hash[key] = [] }
        by_target.each { |name, where| sources[name] = where.values }
        sources
      end

      def add_personal_antigravity_skills(sources, folder)
        return unless File.directory?(folder)

        label = shown(folder)
        skills(folder).each { |path| sources[File.basename(path)][resolved(path)] ||= label }
      end

      # A path that cannot be resolved stays distinct from resolved paths, so duplicates are never hidden.
      def resolved(path)
        [:resolved, File.realpath(path)]
      rescue SystemCallError
        [:unresolved, path]
      end

      def antigravity_plugin_folders
        plugins_root = File.join(@home, ANTIGRAVITY_PLUGINS)
        return [] unless path_present?(plugins_root)

        config = antigravity_plugins_config
        entries(plugins_root).filter_map { |path| antigravity_plugin_skills(path, config) }
      rescue JSON::ParserError, SystemCallError, TypeError, NoMethodError => e
        @unread << "Antigravity plugin skills not read: #{first_line(e.message)}"
        []
      end

      def path_present?(path)
        File.lstat(path)
        true
      rescue Errno::ENOENT
        false
      end

      def antigravity_plugins_config
        raw = read_json(File.join(@home, ANTIGRAVITY_CONFIG), reject_dangling: true)
        object(object(raw, ANTIGRAVITY_CONFIG).fetch('plugins', {}), 'plugins')
      end

      def antigravity_plugin_skills(plugin_dir, config)
        return unless plugin_directory?(plugin_dir)

        name = File.basename(plugin_dir)
        manifest = read_antigravity_manifest(File.join(plugin_dir, 'plugin.json'))
        return unless manifest && antigravity_plugin_enabled?(manifest, name, config)

        skills_dir = File.join(plugin_dir, 'skills')
        [name, skills_dir] if skill_folder_present?(skills_dir)
      rescue JSON::ParserError, SystemCallError, TypeError, NoMethodError => e
        @unread << "#{name} plugin skills not read: #{first_line(e.message)}"
        nil
      end

      def read_antigravity_manifest(path)
        object(read_json(path, optional: false), shown(path))
      rescue Errno::ENOENT
        raise if File.symlink?(path)

        nil
      end

      def plugin_directory?(path)
        File.stat(path).directory?
      rescue Errno::ENOENT, Errno::ENOTDIR, Errno::ELOOP => e
        @unread << "#{shown(path)} not read: #{first_line(e.message)}" if File.symlink?(path)
        false
      rescue SystemCallError => e
        @unread << "#{shown(path)} not read: #{first_line(e.message)}"
        false
      end

      def antigravity_plugin_enabled?(manifest, name, config)
        override = antigravity_config_enabled(name, config)
        disabled = manifest.key?('disabled') ? boolean(manifest['disabled'], 'disabled') : false
        override.nil? ? !disabled : override
      end

      def antigravity_config_enabled(name, config)
        return unless config.key?(name)

        entry = object(config[name], "plugins.#{name}")
        boolean(entry['enabled'], "plugins.#{name}.enabled") if entry.key?('enabled')
      end

      def skill_folder_present?(path)
        stat = File.lstat(path)
        return true if stat.directory? || (stat.symlink? && File.stat(path).directory?)

        @unread << "#{shown(path)} not read: not a directory"
        false
      rescue Errno::ENOENT, Errno::ENOTDIR, Errno::ELOOP
        !stat.nil?
      end

      def boolean(value, label)
        return value if [true, false].include?(value)

        raise TypeError, "#{label} is not a boolean"
      end
    end
  end
end
