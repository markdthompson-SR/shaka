# frozen_string_literal: true

require 'tmpdir'
require_relative '../error'
require_relative 'codex_home'
require_relative 'exclusions'
require_relative 'path_guard'
require_relative 'process'

module Shaka
  # Codex's read-only sandbox limits writes and still reads the whole disk. This permission profile
  # lets its commands read only the source export and basic system files.
  module LocalReviewCodexConfinement
    include LocalReviewExclusions

    PROFILE = 'shaka-local-review'
    # On macOS :minimal includes the shared temporary directories, where a checkout may live.
    SHARED_TEMP = %w[/tmp /private/tmp /var/tmp /private/var/tmp].freeze
    # Opens each path without reading it, and prints the position of every one that opens.
    OPEN = 'n=0; for p do if (exec 3<"$p") 2>/dev/null; then echo $n; fi; n=$((n+1)); done'

    # Codex runs its own file under the profile, which cannot follow a link there, so its real path stays readable.
    def self.profile(export, denied, executable)
      rules = { ':minimal' => 'read' }
      [*SHARED_TEMP.select { |path| File.exist?(path) }, *denied].each { |path| rules[path] = 'deny' }
      [export, executable].each { |path| rules[path] = 'read' }
      table = rules.map { |path, access| "#{path.to_json}=#{access.to_json}" }.join(',')
      ['-c', "permissions.#{PROFILE}.filesystem={#{table}}", '-c', "permissions.#{PROFILE}.network.enabled=false"]
    end

    private

    # Sets the launch profile only after the installed CLI proves it: the export opens and nothing else does.
    def confine_codex!
      return unless reviewer == 'openai/codex' && exclusions?

      executable = LocalReviewPathGuard.safe_executable(ENV.fetch('PATH', ''), 'codex', root)
      # Recorded as absent, so a Codex that appears before the launch cannot start without the checked profile.
      return @options[:codex_executable] = false unless executable

      refuse_user_home!
      confine_executable!(File.realpath(executable))
    end

    # Codex loads its home's instructions before any sandbox applies, and links auth.json outside the sandbox.
    def refuse_user_home!
      sign_in = LocalReviewCodexHome.sign_in_file(@options.fetch(:codex_sign_in_environment, ENV))
      unless sign_in
        refuse_codex!('it has no auth.json sign-in file, so it would start from your own Codex home and load ' \
                      'instructions Shaka does not check')
      end
      if checkout_sign_in?(sign_in)
        refuse_codex!('its auth.json sign-in file resolves inside the checkout or its Git data')
      end
      @options[:codex_sign_in] = sign_in
    end

    def checkout_sign_in?(sign_in)
      [root, *worktrees, git_common_directory].uniq
                                              .filter_map { |path| File.realpath(path) if File.exist?(path) }
                                              .any? { |dir| sign_in == dir || sign_in.start_with?("#{dir}/") }
    end

    def confine_executable!(executable)
      export = @options[:commit_export]
      profile = LocalReviewCodexConfinement.profile(export, [root, git_common_directory].uniq, executable)
      check_opened!(opened_in_sandbox(executable, profile, [export, *protected_paths]))
      @options.merge!(codex_executable: executable,
                      codex_profile: [*profile, '-c', "default_permissions=#{PROFILE.to_json}"])
    end

    def check_opened!(positions)
      refuse_codex!('its sandbox check returned unexpected output') unless positions.all? do |line|
        line.match?(/\A\d+\z/)
      end
      refuse_codex!('its sandbox could not read the source export') unless positions.include?('0')
      refuse_codex!('its sandbox can read the checkout or its Git data') unless positions == ['0']
    end

    def opened_in_sandbox(executable, profile, paths)
      command = [executable, 'sandbox', *profile, '-P', PROFILE, '--', '/bin/sh', '-c', OPEN, 'sh', *paths]
      output, error, status = Dir.mktmpdir('shaka-codex-check-') do |home|
        LocalReviewProcess.capture(command, stdin_data: nil, chdir: home, env: { 'CODEX_HOME' => home },
                                            timeout: @options.fetch(:timeout_seconds))
      end
      return output.lines(chomp: true) if status.respond_to?(:success?) && status.success?

      refuse_codex!("its sandbox check failed: #{stderr_line(error)}")
    end

    # Every local copy Git knows of: the shared Git data, then each worktree and its excluded files.
    def protected_paths
      common = git_common_directory
      copies = [root, *worktrees].uniq.product(['.', *excluded_paths]).map { |tree, path| File.join(tree, path) }
      [common, File.join(common, 'HEAD'), File.join(common, 'objects'), *copies].select { |path| File.exist?(path) }
    end

    def worktrees
      capture(git_executable, '-C', root, 'worktree', 'list', '--porcelain', '-z')
        .split("\0").filter_map { |line| line[/\Aworktree (.+)\z/m, 1] }
    end

    def git_common_directory
      File.realpath(capture(git_executable, '-C', root, 'rev-parse', '--git-common-dir').chomp, root)
    end

    def refuse_codex!(reason)
      raise Shaka::Error, "Shaka cannot keep #{LocalReviewExclusions::LABEL} from Codex because #{reason}. " \
                          'Update or sign in to the Codex CLI, or use the Claude reviewer.'
    end
  end
end
