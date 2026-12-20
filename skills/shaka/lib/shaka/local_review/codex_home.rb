# frozen_string_literal: true

require 'fileutils'
require 'tempfile'
require 'tmpdir'
require_relative '../usage/codex_usage'

module Shaka
  # Codex reads AGENTS.md from CODEX_HOME even with --ignore-rules --ignore-user-config, and a
  # personal rule there can answer the review prompt instead of reviewing. The reviewer starts from
  # a temporary home that links the user's sign-in file and its lock when that file exists. Other
  # sign-in methods keep the original home. Usage gets a copy of an isolated session before cleanup.
  # On Windows the sign-in and usage lookups stay anchored to the original directory.
  # The subprocess still inherits the maintainer's CODEX_HOME when sign-in isolation is not used.
  module LocalReviewCodexHome
    SIGN_IN = 'auth.json'
    SIGN_IN_LOCK = 'auth.lock'

    # A review with excluded files has a Codex profile and must not fall back to the user's unchecked home.
    def self.with_reviewer_home(options, &)
      environment = options.fetch(:codex_sign_in_environment, ENV)
      sign_in = sign_in_file(environment)
      if options.key?(:codex_profile) && (!sign_in || (options[:codex_sign_in] && sign_in != options[:codex_sign_in]))
        raise Error, 'The Codex auth.json sign-in file left before the reviewer started'
      end
      return with_isolated(environment, sign_in_target: options[:codex_sign_in], &) if sign_in

      yield
    end

    def self.sign_in_file(environment = ENV)
      path = File.join(real_home(environment), SIGN_IN)
      File.realpath(path) if File.file?(path)
    end

    def self.session(events, home, environment: ENV)
      home ? keep_session(events, home) : CodexUsage.announced_session(events, environment:)
    end

    # Yields the temporary home; the block returns the process result. A reviewer that survived
    # termination keeps its home, so a late sign-in save still reaches the user's file.
    def self.with_isolated(environment = ENV, sign_in_target: nil)
      home = Dir.mktmpdir('shaka-codex-home-')
      link_sign_in(home, real_home(environment), sign_in_target)
      result = yield home
    ensure
      # Best effort: a cleanup error must not replace the finished review.
      FileUtils.remove_entry(home, true) if home && !survivor?(result)
    end

    # The session `codex exec --json` announced, copied outside the temporary home, or nil. The
    # review itself has already succeeded, so a failed copy only leaves usage UNKNOWN.
    def self.keep_session(events, home)
      session = CodexUsage.announced_session(events, environment: { 'CODEX_HOME' => home })
      return unless session

      copy = Tempfile.create(['shaka-codex-session-', '.jsonl'])
      IO.copy_stream(session, copy)
      copy.close
      copy.path
    rescue SystemCallError, IOError
      discard(copy)
      nil
    end

    # The user's own Codex home; an empty value uses the default, as Codex does. An explicit value is
    # kept as given, since collapsing `..` after a symlink could name another directory.
    def self.real_home(environment = ENV)
      value = environment['CODEX_HOME'].to_s
      return File.join(Dir.home, '.codex') if value.empty?

      File.absolute_path?(value) ? value : File.join(Dir.pwd, value)
    end

    def self.discard(copy)
      return unless copy

      copy.close unless copy.closed?
      FileUtils.rm_f(copy.path)
    rescue SystemCallError, IOError
      nil
    end

    def self.link_sign_in(home, user_home, sign_in_target = nil)
      sign_in = sign_in_target || File.join(user_home, SIGN_IN)
      return unless File.file?(sign_in)

      # Codex opens the lock with create, so the link can point to a file that does not exist yet.
      File.symlink(File.join(user_home, SIGN_IN_LOCK), File.join(home, SIGN_IN_LOCK))
      File.symlink(sign_in, File.join(home, SIGN_IN))
    end

    def self.survivor?(result)
      result.is_a?(Array) && result.last.is_a?(LocalReviewProcess::CleanupError)
    end

    private_class_method :discard, :link_sign_in, :survivor?
  end
end
