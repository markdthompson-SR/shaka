# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'shellwords'
require_relative 'official'
require_relative 'refusal'
require_relative 'session_hook_format'

module Shaka
  module Install
    # Adds or removes a host's SessionStart hook that reports the saved update-check answer when
    # a chat starts, so it reaches the chat without relying on the agent. Other settings stay unchanged.
    class SessionHook
      SETTINGS = '.claude/settings.json'
      SUPPORTED = SessionHookFormat::FORMATS.keys.freeze
      # Any Shaka checkout's helper matches, so a reinstall from a moved checkout replaces the old entry.
      # On Windows its path starts with a drive letter, such as C:/Users/me.
      HELPER = %r{\A(?:[A-Za-z]:)?/.*/skills/shaka/scripts/shaka\z}
      ARGUMENTS = %w[update-check --session-start].freeze

      # Each supported host installation chooses again, so installing with --no-session-hook removes
      # an earlier hook. The hook runs the helper through the host's skill link, so it follows the
      # link when another checkout takes the installation over.
      def self.helper_path(agent, home: Dir.home)
        File.join(home, Official::HOSTS.fetch(agent), 'shaka/scripts/shaka')
      end

      def self.choose(enabled, strict: enabled, home: Dir.home, agent: 'claude')
        helper = helper_path(agent, home:) if enabled
        change = new(helper, home:, agent:).apply(enabled, strict:)
        puts change if change
      end

      # Only the exact command the installer writes: a Shaka helper path followed by ARGUMENTS.
      def self.owned?(hook)
        words = Shellwords.split(hook['command']) if hook.is_a?(Hash) && hook['command'].is_a?(String)
        words&.first&.match?(HELPER) && words.drop(1) == ARGUMENTS
      rescue ArgumentError
        false
      end

      OWNED = method(:owned?)

      # --session-hook, the opt-in from before the hook was the default, still works: it asks for the hook and
      # refuses settings Shaka cannot read.
      def self.validate(options)
        return if options[:session_hook].nil? || options[:agents].intersect?(SUPPORTED)

        flag = "--#{'no-' unless options[:session_hook]}session-hook"
        raise ArgumentError, "#{flag} requires --agent claude or --agent antigravity"
      end

      # Sets or removes the hook once a supported host installation succeeds; maintenance leaves it as it is.
      # The reminder is optional, so by default settings Shaka cannot read skip it and the installation
      # finishes. Only an explicit --session-hook refuses unreadable or unwritable targets before changes.
      def self.around(options, maintenance)
        agents = maintenance ? [] : (options[:agents] & SUPPORTED).uniq
        agents.each { |agent| new(helper_path(agent), agent:).send(:preflight!) } if options[:session_hook]
        yield
        agents.each { |agent| choose(options[:session_hook] != false, strict: options[:session_hook] == true, agent:) }
      end

      def initialize(helper, home: Dir.home, agent: 'claude')
        @format = SessionHookFormat.for(agent)
        @command = [helper, *ARGUMENTS].shelljoin if helper
        @path = File.join(home, @format.path)
      end

      # Returns the change made, or nil when the settings already match.
      def apply(enabled, strict: enabled)
        settings = read(strict:)
        return (skipped if enabled) unless settings
        return if enabled ? installed?(settings) : @format.owned_commands(settings, OWNED).empty?

        change(settings, enabled, strict:)
      end

      private

      def preflight!
        settings = read(strict: true)
        return if installed?(settings)

        target = File.exist?(@path) ? File.realpath(@path) : @path
        refuse('cannot be written') unless writable_parent?(target)
      end

      def installed?(settings) = @format.installed?(settings, OWNED, @command)

      def writable_parent?(target)
        parent = File.dirname(target)
        parent = File.dirname(parent) until File.exist?(parent) || File.symlink?(parent) ||
                                            parent == File.dirname(parent)
        File.directory?(parent) && File.writable?(parent) && File.executable?(parent)
      end

      def change(settings, enabled, strict:)
        @format.remove_owned(settings, OWNED)
        @format.add(settings, @command) if enabled
        write(settings)
        "#{enabled ? 'Set' : 'Removed'} the #{@format.label} update-check hook in #{@path}"
      rescue SystemCallError
        raise if strict || !enabled

        skipped
      end

      def skipped = "Skipped the #{@format.label} update-check hook: Shaka cannot read or write #{@path}"

      # Settings Shaka cannot read (including dangling symlinks) stay untouched: they hold no hook it
      # could remove, and only an explicit --session-hook refuses them.
      def read(strict:)
        return (refuse('cannot be read') if strict) if File.symlink?(@path) && !File.exist?(@path)
        return {} unless File.exist?(@path)

        parse(File.read(@path), strict:)
      rescue SystemCallError
        raise if strict
      end

      def parse(text, strict:)
        settings = JSON.parse(text)
        return settings if @format.valid?(settings)

        refuse(@format.shape_error) if strict
      rescue JSON::ParserError => e
        refuse("are not valid JSON (#{e.message.lines.first.strip})") if strict
      end

      def refuse(problem)
        raise ArgumentError, Refusal.message("#{@format.subject} #{problem}", @path,
                                             'fix that file, or rerun bin/install without --session-hook')
      end

      # Writes beside the real file, so a settings link kept in a dotfiles repository stays a link.
      def write(settings)
        target = File.exist?(@path) ? File.realpath(@path) : @path
        FileUtils.mkdir_p(File.dirname(target), mode: 0o700)
        mode = File.exist?(target) ? File.stat(target).mode & 0o777 : 0o600
        temporary = "#{target}.shaka-#{Process.pid}"
        File.write(temporary, "#{JSON.pretty_generate(settings)}\n", mode: 'wx', perm: mode)
        File.rename(temporary, target)
      ensure
        File.unlink(temporary) if temporary && File.exist?(temporary)
      end
    end
  end
end
