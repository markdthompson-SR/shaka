# frozen_string_literal: true

require 'fileutils'
require_relative '../executable_file'
require_relative 'refusal'

module Shaka
  module Install
    # Outside Windows a clone keeps the user's Git settings, so core.autocrlf=true would check the helper
    # launcher out with a carriage return it cannot start with. An install clones without checking out and
    # reads the setting inside the new repository, where conditional includes apply as they will for the
    # checkout; an update reads its checkout's before merging.
    module LineEndings
      STATE = 'Installation would check out Shaka with Windows line endings, and its helper could not start'

      private

      # like names the command whose environment the checkout or merge that follows uses.
      def refuse_line_ending_conversion(action, like: nil)
        return if ExecutableFile.windows?

        scope, file, value = line_ending_setting(like)
        return unless value == 'true'

        # The destination was empty before this clone, so removing its .git leaves it ready for a rerun.
        FileUtils.rm_rf(File.join(@root, '.git')) if action == :install
        raise ArgumentError, Refusal.message(STATE, "core.autocrlf=true for #{@root}, read from #{file || scope}",
                                             line_ending_step(action, scope, file))
      end

      def line_ending_setting(like)
        output, _, status = run_git('config', '--show-scope', '--show-origin', '-z', '--type=bool-or-str', '--get',
                                    'core.autocrlf', like:)
        return unless status.success?

        scope, origin, value = output.split("\0")
        file = origin.delete_prefix('file:') if origin.start_with?('file:')
        # Resolved through the filesystem while .git still exists, as Git opened it: .. after a symlink, or a
        # template include that climbs out of .git, then names the file that survives the cleanup.
        file = File.join(@root, file) if file && !File.absolute_path?(file)
        file = File.realpath(file) if file && File.exist?(file)
        [scope, file, value]
      end

      # The step names the file Git read rather than printing a command: where a write in the person's shell
      # lands depends on their environment, and a write to another file can lose to this one. A new
      # repository's own .git files were copied from the Git template and are removed with it; a file the
      # template includes from elsewhere is named like any other.
      def line_ending_step(action, scope, file)
        rerun = action == :update ? 'the update' : 'the installer'
        copied = File.join(@root, '.git', '')
        if action == :install && file&.start_with?(copied)
          "set core.autocrlf to input or false in #{file.delete_prefix(copied)} in your Git template, which the " \
            "new repository copied, then rerun #{rerun}"
        else
          "set core.autocrlf to input or false in #{file || "your #{scope} Git settings"}, then rerun #{rerun}"
        end
      end
    end
  end
end
