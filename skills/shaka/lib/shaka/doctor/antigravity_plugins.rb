# frozen_string_literal: true

require_relative '../install/antigravity_plugin_discovery'

module Shaka
  class Doctor
    # Antigravity global skill folders and enabled plugins under ~/.gemini/config/plugins.
    module AntigravityPlugins
      ANTIGRAVITY_SKILLS = Install::AntigravityPluginDiscovery::SKILLS_RELATIVE
      ANTIGRAVITY_FOLDERS = Install::AntigravityPluginDiscovery::PERSONAL_SKILL_FOLDERS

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
        folders, unread = Install::AntigravityPluginDiscovery.enabled_skill_folders(home: @home)
        @unread.concat(unread)
        folders
      end
    end
  end
end
