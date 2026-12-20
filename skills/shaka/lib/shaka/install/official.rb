# frozen_string_literal: true

require 'shellwords'
require_relative 'checkout'
require_relative 'locations'
require_relative 'official_links'
require_relative 'official_location'
require_relative 'direct_source'
require_relative 'link_lock'
require_relative 'ruby_record'
require_relative 'take_over'
require_relative 'take_over_owner'

module Shaka
  module Install
    # Keeps the official skill in one dedicated checkout, separate from PR trial packages.
    class Official
      include LinkLock
      include OfficialLocation
      include RubyRecord
      include TakeOver
      include TakeOverOwner

      HOSTS = Locations::HOSTS

      def initialize(source, options)
        @selected = selected_directory(source, options)
        @agents = options.fetch(:agents)
        @skills_dir = options[:skills_dir]
        @options = options
        @names = options.fetch(:names).uniq
        refuse_settings_location(@selected, source, options)
        @owner = owning_checkout(@selected, @skills_dir, registered_source(source)) if options[:take_over]
        @source = source
        @checkout = Checkout.new(@selected, **source_options(options), fresh_install: fresh_command(source, options),
                                                                       skills_dir: @skills_dir, installer: source)
      end

      def run(action)
        plugin_target = antigravity_plugin_target(action)
        return run_antigravity_plugin(action, plugin_target) if plugin_target

        prepare_checkout(action)
        return verify(targets_for(action)) if action == :verify

        @owner ? take_over : with_lock(File.join(@checkout.root, '.git')) { install(action) }
        finish_install
      end

      private

      def install(action)
        @checkout.prepare(action)
        targets = targets_for(action)
        links = targets.map { |target| links_for(target) }
        links.each { |entry| entry.check(@checkout.root) }
        advance(action, targets)
        record_ruby
        switch_links(links)
        verify(targets)
      end

      # A missing recorded Ruby is replaced first, so an update can verify the checkout; a working one
      # changes only after the update succeeds, so a refused update leaves it alone.
      def advance(action, targets)
        record_ruby unless recorded_ruby?
        @checkout.clear_staging
        update(targets) if action == :update && !@checkout.pending?
        @checkout.save(targets, identity(targets))
      end

      def update_reminder
        if @checkout.release?
          return puts "Pinned Shaka release #{@checkout.record['release']}; install another version in a new " \
                      'directory with --take-over, keeping this checkout for active chats and rollback.'
        end

        puts "Keep Shaka updated: #{Shellwords.escape(File.join(@checkout.root, 'skills/shaka/scripts/shaka'))} " \
             'install --update (finish active Shaka chats first; start a new chat afterward).'
      end

      def update(targets)
        # A pulled checkout no longer matches its recorded identity; the update re-records it.
        verify(targets, identity: !@checkout.drifted?)
        @checkout.update { |root| identity(targets, root) }
      end

      def switch_links(links) = links.each { |entry| entry.switch_all(@checkout.root) }

      def targets_for(_action)
        recorded = @checkout.record&.fetch('targets') || []
        return recorded if retain_targets?(recorded)

        (recorded + requested_targets).to_h { |target| [target.fetch('directory'), target] }.values
      end

      def retain_targets?(recorded) = !recorded.empty? && @agents.empty? && !@skills_dir && @names == ['shaka']

      def requested_targets
        selected_directories.map do |directory|
          target = { 'directory' => File.expand_path(directory), 'names' => @names }
          target['names'] = (@names + links_for(target).existing_names).uniq
          target
        end
      end

      def selected_directories
        return [@skills_dir] if @skills_dir && @agents.empty?

        raise ArgumentError, 'Choose --skills-dir or --agent, not both' if @skills_dir

        return default_directories if @agents.empty?

        @agents.uniq.map { |agent| File.join(Dir.home, host_directory(agent)) }.uniq
      end

      def host_directory(agent) = HOSTS.fetch(agent) { raise ArgumentError, "Unknown coding agent: #{agent}" }

      def default_directories
        return @checkout.record.fetch('targets').map { |target| target.fetch('directory') } if @checkout.record

        [File.join(Dir.home, HOSTS.fetch('codex'))]
      end

      def links_for(target, previous_source: nil)
        reinstall = SettingsLocation.reinstall(@checkout.root, installer: @source)

        OfficialLinks.new(target.fetch('directory'), File.join(Dir.home, '.local/share/shaka/installs'),
                          @checkout.root, target.fetch('names'), previous_source:, reinstall:)
      end

      def identity(targets, root = @checkout.root)
        names = targets.flat_map { |target| target.fetch('names') }.uniq
        tree = Tree.new(names, source_root: root)
        DirectSource.new(root, names, tree).identity(tree.hash(root))
      end

      def verify_identity(targets)
        raise ArgumentError, 'Recorded installation identity differs' unless
          identity(targets) == @checkout.record['identity']
      end

      def verify(targets, identity: true)
        targets.each { |target| links_for(target).verify(@checkout.root) }
        verify_identity(targets) if identity
        verify_ruby(targets)
        puts "Verified Shaka installation: #{@checkout.root} (#{@checkout.revision[0, 7]})"
      end
    end
  end
end
