# frozen_string_literal: true

require_relative 'antigravity_plugin'
require_relative 'antigravity_plugin_verification'
require_relative 'settings_location'

module Shaka
  module Install
    # Keeps the source checkout out of the settings location and says where an install put everything.
    module OfficialLocation
      private

      def selected_directory(source, options)
        options[:directory] || (source if options[:take_over]) || registered_source(source) ||
          File.join(Dir.home, Locations::SOURCE)
      end

      # Runs before anything touches the destination, so a refused --directory leaves no folder behind.
      def refuse_settings_location(selected, source, options)
        root = SettingsLocation.resolved(selected)
        return unless SettingsLocation.inside?(root, Dir.home)

        state = "Installation checkout is under #{File.join(Dir.home, Locations::SETTINGS)}, where Shaka keeps " \
                'settings, not source'
        raise ArgumentError, old_install(state, root, source) if registered?(root)

        raise ArgumentError, Refusal.message(state, root, fresh_command(source, options))
      end

      def refuse_plugin_location(selected, source, options)
        return unless AntigravityPlugin.inside_plugins_dir?(selected, home: Dir.home)

        root = SettingsLocation.resolved(selected)
        state = "Installation checkout is under #{AntigravityPlugin.plugins_dir}, where Antigravity keeps " \
                'plugins, not Shaka source checkouts'
        raise ArgumentError, old_install(state, root, source) if registered?(root)

        raise ArgumentError, Refusal.message(state, root, fresh_command(source, options))
      end

      def antigravity_plugin_target(action)
        return if action == :install || !AntigravityPlugin.present?
        return @selected if AntigravityPlugin.canonical_path?(@selected)
        return @source if !@options[:directory] && AntigravityPlugin.canonical_path?(@source)

        nil
      end

      def run_antigravity_plugin(action, target)
        if action == :verify
          manifest = AntigravityPluginVerification.verify!(target)
          puts "Verified Antigravity plugin: #{target} (#{manifest['version']})"
          return
        end

        raise ArgumentError, Refusal.message('This Shaka installation is managed as an Antigravity plugin',
                                             target, AntigravityPlugin::UPDATE_GUIDANCE)
      end

      def print_antigravity_coexistence
        note = AntigravityPlugin.coexistence_note(shared_antigravity_skills: installs_antigravity_skills?)
        puts note if note
      end

      def installs_antigravity_skills?
        shared = AntigravityPluginDiscovery.personal_skill_paths(home: Dir.home)
                                           .flat_map { |path| path_spellings(path) }
        installed = Array(@checkout.record&.fetch('targets'))
                    .flat_map { |target| path_spellings(target.fetch('directory')) }
        installed.intersect?(shared)
      end

      def path_spellings(path) = [File.expand_path(path), SettingsLocation.resolved(path)].uniq

      def prepare_checkout(action)
        refuse_plugin_location(@selected, @source, @options)
        refuse_unregistered(action)
        @checkout.prepare(action)
        @checkout.check_development_use(action)
      end

      def finish_install
        location_summary
        update_reminder
        print_antigravity_coexistence
      end

      # An unreadable record names no custom folder; the take-over itself reports the record problem.
      def recorded(root)
        Checkout.new(root).read_record
      rescue ArgumentError
        nil
      end

      def registered?(root) = File.file?(File.join(root, '.git', Checkout::RECORD))
      def registered_source(source) = (source if registered?(source))

      # Maintenance needs a registered checkout. The record is read before any Git command, so a missing
      # checkout gets the installer that registers one instead of a directory error. A .git file, as a
      # linked worktree has, is left to the checkout's own refusal.
      def refuse_unregistered(action)
        root = @checkout.root
        return if action == :install || registered?(root) || File.file?(File.join(root, '.git'))

        # A registered checkout's installer reinstalls itself without --directory, so it always names the folder.
        default = SettingsLocation.resolved(SettingsLocation.default_directory(Dir.home))
        directory = (['--directory', root] unless SettingsLocation.resolved(root) == default && !registered?(@source))
        raise ArgumentError, Refusal.message('No Shaka installation is registered here', root,
                                             Refusal.command(File.join(@source, 'bin/install'), *directory))
      end

      def old_install(state, root, installer)
        step = SettingsLocation.outside_decision(Dir.home) if SettingsLocation.outside?(installer, root)
        step ||= SettingsLocation.take_over(root, Dir.home, recorded(root)) || SettingsLocation.decision(Dir.home)
        Refusal.message("#{state}; this location is no longer supported", root, step,
                        note: 'The take-over leaves this checkout in place; delete it afterward')
      end

      # The same selections, installed into the default location instead.
      def fresh_command(source, options)
        towers = @names.filter_map { |name| SettingsLocation::TOWERS[name] }.uniq
        Refusal.command(File.join(source, 'bin/install'), '--directory', SettingsLocation.default_directory(Dir.home),
                        *selections(options), *@agents.flat_map { |agent| ['--agent', agent] }, *towers,
                        *('--take-over' if options[:take_over]),
                        *('--no-session-hook' if options[:session_hook] == false))
      end

      def selections(options)
        values = { '--repository' => options[:repository] && Refusal.url(options[:repository]),
                   '--branch' => options[:branch], '--release' => options[:release],
                   '--skills-dir' => options[:skills_dir] }
        values.compact.flat_map { |flag, value| [flag, value] }
      end

      def location_summary
        directories = @checkout.record.fetch('targets').map { |target| target.fetch('directory') }
        puts "Source checkout: #{@checkout.root} at #{@checkout.revision[0, 7]} (Shaka source, not configuration)"
        puts "Skills folders: #{directories.join(', ')}"
        puts "Settings: each project's #{File.join(Locations::SETTINGS, 'shaka', '')} and " \
             "~/#{File.join(Locations::SETTINGS, 'trusted-github-actors.yml')}"
      end
    end
  end
end
