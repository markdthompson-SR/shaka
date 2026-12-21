# frozen_string_literal: true

require_relative '../executable_file'
require_relative 'antigravity_plugin'
require_relative 'directory_safety'

module Shaka
  module Install
    # Performs offline structural and safety verification of a native Antigravity plugin installation
    # (canonical location, ownership/modes across all bundled skills, entry-point files, copied checkout
    # record refusal, manifest, and config.json) without executing plugin code. It verifies structural
    # entry points and filesystem safety rather than every Ruby require_relative dependency.
    class AntigravityPluginVerification
      include DirectorySafety

      # Typed error for unsafe ownership/mode checks that cannot be cleared with chmod go-w.
      class UnsafeEntry < ArgumentError; end

      REQUIRED_DIRS = %w[skills skills/shaka skills/shaka/scripts].freeze
      REQUIRED_FILES = %w[plugin.json skills/shaka/SKILL.md skills/shaka/scripts/shaka
                          skills/shaka/scripts/shaka.rb].freeze
      SAFE_TREES = %w[skills].freeze

      def self.verify!(root, home: Dir.home) = new(root, home:).verify!
      def self.summary(home: Dir.home) = AntigravityPluginInspection.summary(home:)

      def initialize(root, home: Dir.home)
        @root = root
        @home = home
      end

      def verify!
        verify_location!
        verify_safe_directory_typed!(@root)
        AntigravityPluginInspection.verify_no_install_records!(@root)
        verify_required_entries!
        verify_tree_safety!
        manifest = AntigravityPlugin.read_manifest(@root)
        verify_config!(manifest)
        manifest
      end

      private

      def verify_location!
        return if AntigravityPlugin.canonical_root?(@root, home: @home)

        raise ArgumentError,
              "Antigravity plugin must be a non-symlinked directory at #{AntigravityPlugin.path(home: @home)}"
      end

      def verify_safe_directory_typed!(path)
        verify_safe_directory(path, 'Antigravity plugin')
      rescue DirectorySafety::Unsafe
        raise
      rescue ArgumentError => e
        raise UnsafeEntry, e.message
      end

      def verify_required_entries!
        REQUIRED_DIRS.each { |rel| require_entry!(rel, :dir) }
        REQUIRED_FILES.each { |rel| require_entry!(rel, :file) }
        helper = File.join(@root, 'skills/shaka/scripts/shaka')
        raise ArgumentError, "Plugin helper is not executable: #{helper}" unless ExecutableFile.executable?(helper)
      end

      def require_entry!(rel, kind)
        full = File.join(@root, rel)
        raise ArgumentError, "Antigravity plugin #{rel} is a symbolic link: #{full}" if File.symlink?(full)
        return if kind == :dir ? File.directory?(full) : File.file?(full)

        raise ArgumentError, "Missing Antigravity plugin #{kind == :dir ? 'directory' : 'file'}: #{rel}"
      end

      def verify_tree_safety!
        check_entry_safety!(File.join(@root, 'plugin.json'))
        SAFE_TREES.each { |tree| check_tree_safety!(File.join(@root, tree)) }
      end

      # Uses Dir.children rather than Dir.glob so unreadable subdirectories fail with EACCES instead of being skipped.
      def check_tree_safety!(base)
        check_entry_safety!(base)
        Dir.children(base).sort.each do |name|
          child = File.join(base, name)
          entry = check_entry_safety!(child)
          check_tree_safety!(child) if entry.directory?
        end
      end

      def check_entry_safety!(full)
        entry = File.lstat(full)
        raise ArgumentError, "Antigravity plugin contains a symbolic link: #{full}" if entry.symlink?
        raise ArgumentError, "Antigravity plugin entry is not a regular file or directory: #{full}" unless
          entry.file? || entry.directory?
        raise ArgumentError, "Antigravity plugin file is not readable: #{full}" if entry.file? && !File.readable?(full)

        verify_entry_owner_and_mode!(full, entry)
        entry
      end

      def verify_entry_owner_and_mode!(full, entry)
        verify_entry_owner_and_special_bits!(full, entry)
        return unless entry.mode.anybits?(0o022)

        refuse_unsafe("Antigravity plugin is unsafe: #{full} #{DirectorySafety::WRITABLE}",
                      DirectorySafety::WRITABLE, full, entry)
      rescue ArgumentError => e
        raise e.is_a?(DirectorySafety::Unsafe) ? e : UnsafeEntry.new(e.message)
      end

      def verify_entry_owner_and_special_bits!(full, entry)
        unless trusted_owner?(entry)
          raise UnsafeEntry,
                "Antigravity plugin is unsafe: #{full} #{owner_reason(entry.uid, hidden: hidden_owner?(entry.uid))}"
        end
        forbidden = entry.directory? ? 0o5000 : 0o7000
        raise UnsafeEntry, "Antigravity plugin has special permission bits: #{full}" if entry.mode.anybits?(forbidden)
      end

      def verify_config!(manifest)
        state = AntigravityPlugin.config_state(home: @home, manifest:)
        raise ArgumentError, state['error'] if state['error']
      end
    end

    # Summarizes an Antigravity plugin's offline status for install --status without raising.
    module AntigravityPluginInspection
      FORBIDDEN_INSTALL_RECORDS = %w[.git/shaka-install.json .git/shaka-ruby .shaka-install.json].freeze

      module_function

      def verify_no_install_records!(root)
        records = FORBIDDEN_INSTALL_RECORDS + AntigravityLegacyCheckout.retired_record_paths(root)
                                                                       .map { |p| ".git/#{File.basename(p)}" }
        records.each do |rel|
          full = File.join(root, rel)
          next unless File.exist?(full) || File.symlink?(full)

          raise ArgumentError, "Antigravity plugin contains a copied checkout record (#{rel}); " \
                               'install from a Git repository URL or clean checkout instead of an installed checkout'
        end
      end

      def summary(home: Dir.home)
        root = AntigravityPlugin.path(home:)
        return native_summary(root, home:) if AntigravityPlugin.present?(home:)
        return retired_summary(root, home:) if AntigravityPlugin.retired_legacy_checkout_with_manifest?(root)

        nil
      end

      def retired_plugin_checkouts(home: Dir.home)
        AntigravityPlugin.retired_plugin_checkout_paths(home:, exclude_canonical: true).map do |root|
          retired_summary(root, home:)
        end
      end

      def native_summary(root, home:)
        manifest = read_manifest(root)
        state = AntigravityPlugin.config_state(home:)
        status = check(root, home:)
        { 'path' => resolved_or_self(root), 'version' => manifest&.fetch('version', nil),
          'enabled' => state['enabled'], 'disabled_by' => state['disabled_by'], 'config_error' => state['error'],
          'error' => status[:error], 'unsafe' => status[:unsafe], 'unsafe_step' => status[:unsafe_step] }
      end

      def retired_summary(root, home:)
        state = AntigravityPluginDiscovery.plugin_state(root, name: File.basename(root), home:)
        version = state['manifest']&.fetch('version', nil)
        version = nil unless version.is_a?(String) && version.match?(AntigravityPlugin::VERSION_PATTERN)
        { 'path' => resolved_or_self(root), 'version' => version,
          'enabled' => state['enabled'], 'disabled_by' => state['disabled_by'], 'config_error' => state['error'],
          'manifest_error' => state['manifest_error'], 'retired_checkout' => true }
      end

      def check(root, home: Dir.home)
        AntigravityPluginVerification.verify!(root, home:)
        { error: nil, unsafe: false, unsafe_step: nil }
      rescue DirectorySafety::Unsafe => e
        { error: e.detail, unsafe: true, unsafe_step: e.step }
      rescue AntigravityPluginVerification::UnsafeEntry => e
        { error: e.message, unsafe: true, unsafe_step: nil }
      rescue ArgumentError, SystemCallError => e
        { error: e.message, unsafe: false, unsafe_step: nil }
      end

      def read_manifest(root)
        AntigravityPlugin.read_manifest(root)
      rescue ArgumentError, SystemCallError
        nil
      end

      def resolved_or_self(path)
        File.realpath(path)
      rescue SystemCallError
        path
      end
    end
  end
end
