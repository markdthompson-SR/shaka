# frozen_string_literal: true

require 'open3'
require 'rbconfig'
require 'shellwords'
require_relative '../executable_file'
require_relative 'checkout_git'

module Shaka
  module Install
    # Runs one next command from install --status. Off Windows it runs through sh, as it always did. A
    # PowerShell user has no sh, ln, or mv, and Windows cannot start bin/install from its first line, so
    # there it runs without a shell: status quotes every word with Shellwords, so splitting recovers them.
    # Git runs as printed, the installer runs under this Ruby, and the link is replaced here. Any other
    # command, such as the rename that retires an orphan record, is refused and left to the person.
    class RepairStep
      # Git variables such as GIT_DIR, or a config file that sets core.worktree, would point the step's
      # git -C at another repository; status reads without them, so the step runs without them too. Only
      # the SSH and password-prompt settings a fetch needs stay.
      KEPT_GIT = CheckoutGit::AUTHENTICATION_ENV.grep_v(/\AGIT_CONFIG/).freeze
      # The installer starts as the helper does, so a project's RUBYOPT and gems stay out of it.
      RUBY = [RbConfig.ruby, '--disable-gems', '--disable-rubyopt'].freeze

      def self.environment(names = ENV.keys) = CheckoutGit.environment(KEPT_GIT, names)

      def initialize(command, environment = self.class.environment, windows: ExecutableFile.windows?)
        @command = command
        @environment = environment
        @windows = windows
      end

      # The output, and whether the command succeeded. On Windows a failed part stops the parts after it, as
      # && does.
      def call
        return capture(['sh', '-c', @command]) unless @windows

        output = +''
        success = @command.split(' && ').all? do |part|
          text, passed = run(part)
          output << text
          passed
        end
        [output, success]
      end

      private

      # A refused command is shown exactly as status printed it, so a person can paste it.
      def run(part)
        case (words = Shellwords.split(part))
        in ['git', _, *] then capture(words)
        in ['ln', '-sfn', target, link] then relink(target, link)
        in [installer, *] if installer.end_with?('/bin/install') then install(words)
        else ["Repair cannot run this command; run it yourself: #{part}\n", false]
        end
      rescue SystemCallError => e
        ["#{e.message}\n", false]
      end

      # A shell refuses an installer the person running repair may not execute, so this does too.
      def install(words)
        return capture([*RUBY, *words]) if ExecutableFile.executable?(words.first)

        ["Repair cannot run #{words.first}: you may not execute it\n", false]
      end

      def capture(words)
        output, process = Open3.capture2e(@environment, *words)
        [output, process.success?]
      end

      # The new link exists before the old one goes, so a link this process may not create leaves the old
      # one in place. Only a link is replaced: a folder or file at the path stops the step. A link already
      # at the staging path is someone else's, so it stops the step too and stays.
      def relink(target, link)
        raise Errno::EEXIST, link if File.exist?(link) && !File.symlink?(link)

        staged = "#{link}.shaka-repair-#{Process.pid}"
        File.symlink(target, staged)
        begin
          replace(staged, link)
        ensure
          File.unlink(staged) if File.symlink?(staged)
        end
        ['', true]
      end

      def replace(staged, link)
        File.rename(staged, link)
      rescue SystemCallError
        raise unless File.symlink?(link)

        swap(staged, link)
      end

      # Windows refuses a rename over a link to a folder, so there the old link goes first, and comes back
      # when the rename still fails.
      def swap(staged, link)
        old = File.readlink(link)
        File.unlink(link)
        File.rename(staged, link)
      rescue SystemCallError
        File.symlink(old, link) if old && !File.symlink?(link) && !File.exist?(link)
        raise
      end
    end
  end
end
