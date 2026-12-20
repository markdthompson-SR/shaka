# frozen_string_literal: true

require 'open3'
require 'shellwords'
require_relative 'antigravity_plugin'
require_relative 'checkout_git'
require_relative 'settings_location'
require_relative 'status_states'

module Shaka
  module Install
    # Reports source checkouts Shaka no longer supports, each with the one command that replaces it. A linked
    # worktree is cloned again into the default location; a checkout under the settings path is taken over.
    class StatusUnsupported
      DECIDE = "Reinstall into ~/#{Locations::SOURCE} from the branch you use, with the hosts, skills " \
               'folders, and towers you use (one bin/install run per host whose towers differ); ' \
               'see official-installation.md.'.freeze

      SETTINGS_DETAIL = "the source checkout sits under ~/#{Locations::SETTINGS}, where Shaka keeps settings; " \
                        'move its links to a checkout at '.freeze
      PLUGINS_DETAIL = "the source checkout sits under ~/#{AntigravityPlugin::PLUGINS_RELATIVE}, where " \
                       'Antigravity keeps plugins; move its links to a checkout at '.freeze

      def initialize(inventory)
        @inventory = inventory
      end

      def findings
        settings_location + @inventory.worktrees.map do |root|
          replace('C3', root, 'the source checkout is a linked worktree, which goes away when its branch is cleaned up',
                  selected(root, @inventory.links_to(root)))
        end
      end

      private

      # A registered checkout under the settings folder or Antigravity plugins folder in HOME.
      def settings_location
        home = @inventory.home
        @inventory.checkouts.values.filter_map do |checkout|
          detail = unsupported_location_detail(checkout.root, home)
          next unless detail

          command = SettingsLocation.take_over(checkout.root, home, checkout.record)
          StatusStates.finding('E1', checkout.root, detail + @inventory.default_directory,
                               command:, decision: (SettingsLocation.decision(home) unless command))
        end
      end

      def unsupported_location_detail(root, home)
        return SETTINGS_DETAIL if SettingsLocation.inside?(root, home)
        return PLUGINS_DETAIL if AntigravityPlugin.inside_plugins_dir?(root, home:)

        nil
      end

      # The host folders and skills the worktree serves, and the origin to clone it from again.
      def selected(root, links)
        hosts = links.group_by { |link| File.dirname(link['path']) }
        { 'directories' => hosts.keys, 'names' => links.map { |link| link['name'] },
          'targets' => hosts.values.map { |group| group.map { |link| link['name'] }.sort },
          'repository' => origin(root), 'branch' => tracked(root) }
      end

      # Reading one config value or ref runs no program the checkout's config names.
      def origin(root) = read(root, 'config', '--get', 'remote.origin.url')

      # The origin branch the worktree tracks; nil when it tracks none.
      def tracked(root)
        branch = read(root, 'rev-parse', '--abbrev-ref', '--symbolic-full-name', '@{u}')
        branch.delete_prefix('origin/') if branch&.start_with?('origin/')
      end

      def read(root, *)
        output, process = Open3.capture2e(CheckoutGit.environment, 'git', '-C', root, *)
        value = output.strip
        value if process.success? && !value.empty?
      end

      def replace(id, root, reason, selection)
        detail = "#{reason}; reinstall into #{@inventory.default_directory}"
        hosts = hosts(selection['directories'].uniq)
        return StatusStates.finding(id, root, detail, decision: DECIDE) unless hosts && command?(selection)

        rerun = recovery(@inventory.links_to(root), install_step(selection, hosts))
        clone = "git clone #{escape('--branch', 'main', repository(selection), @inventory.default_directory)}"
        StatusStates.finding(id, root, "#{detail}. If the install fails, the old links come back; fix what it names, " \
                                       "then rerun everything after the clone: #{rerun}",
                             command: "#{clone} && #{rerun}")
      end

      # The old links go first, because the installer refuses links another checkout owns. If removing
      # them or the install fails, the block puts every old link back, so the hosts keep a working Shaka.
      def recovery(links, install)
        return install if links.empty?

        removal = "rm -f -- #{escape(*links.map { |link| link['path'] })}"
        "{ { #{removal} && #{install}; } || { #{restore(links)}; false; }; }"
      end

      def restore(links) = links.map { |link| "ln -sfn #{escape(link['target'], link['path'])}" }.join('; ')

      def install_step(selection, hosts)
        target = @inventory.default_directory
        escape(File.join(target, 'bin/install'), '--directory', target, *source(selection), *hosts, *towers(selection))
      end

      # One command can repeat one selection for every host, into a destination git clone accepts. It
      # reinstalls main: another tracked branch may be a feature branch that goes away, so it gets a decision.
      def command?(selection)
        selection['branch'] == 'main' && !File.exist?(@inventory.default_directory) &&
          selection['targets'].uniq.size == 1 && !StatusStates.credentials?(selection['repository'])
      end

      def repository(selection) = selection['repository'] || Checkout::REPOSITORY

      def source(selection)
        repository(selection) == Checkout::REPOSITORY ? [] : ['--repository', repository(selection)]
      end

      # Hosts take --agent; one custom folder takes --skills-dir; the installer accepts no mix of the two.
      def hosts(directories)
        agents = directories.map { |directory| agent(directory) }
        return agents.flat_map { |name| ['--agent', name] } if agents.all?

        ['--skills-dir', directories.first] if directories.size == 1
      end

      def agent(directory)
        forms = [File.expand_path(directory), @inventory.real(directory)].compact
        Official::HOSTS.find do |_name, path|
          host = File.join(@inventory.home, path)
          forms.include?(host) || forms.include?(@inventory.real(host))
        end&.first
      end

      def towers(selection) = selection['names'].filter_map { |name| SettingsLocation::TOWERS[name] }.uniq
      def escape(*words) = words.map { |word| Shellwords.escape(word) }.join(' ')
    end
  end
end
