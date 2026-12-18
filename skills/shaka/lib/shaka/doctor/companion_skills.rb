# frozen_string_literal: true

require 'json'
require_relative 'check'
require_relative 'companion_skills_text'
require_relative '../executable_file'
require_relative '../install/locations'
require_relative 'antigravity_plugins'

module Shaka
  class Doctor
    # Reports skills that one coding agent loads twice and skill links that point nowhere.
    # Each agent reads only its own folder(s), so the same name in two agents' folders is normal;
    # Claude Code and Antigravity also load enabled user plugins' skills beside their personal
    # folders. Report-only: nothing here changes a folder.
    class CompanionSkills
      include Check
      include CompanionSkillsText
      include AntigravityPlugins

      NAME = 'Companion skills'
      CLAUDE = Install::Locations::HOSTS.fetch('claude')
      PLUGINS = File.join('.claude', 'plugins', 'installed_plugins.json')
      SETTINGS = File.join('.claude', 'settings.json')
      # NONBLOCK keeps a named pipe from stalling doctor. On Windows Ruby gives it WRONLY's value, 1, so
      # the file would open for writing only and the read would raise IOError.
      READ_FLAGS = File::RDONLY | (ExecutableFile.windows? ? 0 : File::NONBLOCK)

      def initialize(home:)
        @home = home
        @unread = []
      end

      def call
        return check(NAME, 'degraded', 'not checked: no home directory') unless @home

        paths = (Install::Locations::HOSTS.values + [ANTIGRAVITY_SKILLS]).uniq.map { |rel| File.join(@home, rel) }
        plugins = antigravity_plugin_folders
        all_paths = paths + plugins.map(&:last)
        report(all_paths.count { File.directory?(it) }, broken_entries(all_paths), duplicates(plugins))
      end

      private

      def duplicates(plugins) = { 'Claude Code' => claude_duplicates, 'Antigravity' => antigravity_duplicates(plugins) }

      # An unreadable folder is named in the report; the other folders are still checked.
      def entries(folder)
        Dir.children(folder).reject { |name| name.start_with?('.') }.sort.map { |name| File.join(folder, name) }
      rescue SystemCallError => e
        @unread << "#{shown(folder)} not read: #{first_line(e.message)}"
        []
      end

      # A skills folder can itself be a link that points nowhere.
      def broken_entries(paths)
        paths.select { |path| File.symlink?(path) && broken?(path) } +
          paths.select { |path| File.directory?(path) }.flat_map { |folder| broken_links(folder) }
      end

      # A skill folder can hold a SKILL.md link that points nowhere, which drops the skill just the same.
      def broken_links(folder)
        entries(folder).flat_map { |p| [p, File.join(p, 'SKILL.md')].select { |l| File.symlink?(l) && broken?(l) } }
      end

      # A target that cannot be reached is unread, not broken, so a working link is never called broken.
      def broken?(path)
        File.stat(path)
        false
      rescue Errno::ENOENT, Errno::ENOTDIR, Errno::ELOOP
        true
      rescue SystemCallError => e
        @unread << "#{shown(path)} not read: #{first_line(e.message)}"
        false
      end

      # Only a folder holding SKILL.md loads as a skill, so a broken link or stray file is no copy.
      def skills(folder) = entries(folder).select { |path| skill?(path) }

      # A skill this account cannot read is named, so it never silently drops out of the comparison.
      def skill?(path)
        File.stat(File.join(path, 'SKILL.md')).file?
      rescue Errno::ENOENT, Errno::ENOTDIR, Errno::ELOOP
        false
      rescue SystemCallError => e
        @unread << "#{shown(path)} not read: #{first_line(e.message)}"
        false
      end

      # { name => [where Claude Code loads it from, ...] } for names it loads more than once.
      def claude_duplicates
        sources = Hash.new { |hash, key| hash[key] = [] }
        add_skills(sources, File.join(@home, CLAUDE))
        add_plugin_skills(sources)
        sources.select { |_name, where| where.length > 1 }
      end

      def add_skills(sources, folder, label = shown(folder))
        skills(folder).each { |path| sources[File.basename(path)] << label } if folder && File.directory?(folder)
      end

      def add_plugin_skills(sources)
        enabled_plugins.each { |key, installs| add_plugin(sources, plugin(key), installs) }
      rescue JSON::ParserError, SystemCallError, TypeError, NoMethodError => e
        @unread << "Claude Code plugin skills not read: #{first_line(e.message)}"
      end

      # A plugin record that cannot be read is named; the other plugins are still checked.
      def add_plugin(sources, name, installs)
        user = user_install(installs)
        add_skills(sources, File.join(install_path(user), 'skills'), "#{name} plugin") if user
      rescue KeyError, TypeError, NoMethodError, ArgumentError => e
        @unread << "#{name} plugin skills not read: #{first_line(e.message)}"
      end

      def user_install(installs)
        raise TypeError, 'record is not a list of objects' unless installs.is_a?(Array) && installs.all?(Hash)

        installs.find { |install| install['scope'] == 'user' }
      end

      # A relative path would resolve against wherever doctor runs, not the plugin.
      def install_path(user)
        path = user.fetch('installPath')
        raise ArgumentError, "installPath #{path} is not absolute" unless File.absolute_path?(path)

        path
      end

      def plugin(key) = key.to_s.split('@').first

      # Claude Code loads a user-scope plugin only while settings.json marks it enabled.
      def enabled_plugins
        enabled = object(object(json(SETTINGS), SETTINGS).fetch('enabledPlugins', {}), 'enabledPlugins')
        object(object(json(PLUGINS), PLUGINS).fetch('plugins', {}), 'plugins').select { |key, _| enabled[key] == true }
      end

      # These files are Claude Code's own; a changed shape degrades the check instead of finding no plugins.
      def object(value, label) = value.is_a?(Hash) ? value : raise(TypeError, "#{label} is not a JSON object")

      # Only a missing file means no plugins; a file this account cannot reach is reported.
      def json(relative) = read_json(File.join(@home, relative))

      def read_json(path, optional: true, reject_dangling: false)
        File.open(path, READ_FLAGS) do |io|
          raise TypeError, "#{shown(path)} is not a regular file" unless io.stat.file?

          JSON.parse(io.read)
        end
      rescue Errno::ENOENT
        raise if !optional || (reject_dangling && File.symlink?(path))

        {}
      rescue JSON::ParserError
        raise JSON::ParserError, "#{shown(path)} is not valid JSON"
      end
    end
  end
end
