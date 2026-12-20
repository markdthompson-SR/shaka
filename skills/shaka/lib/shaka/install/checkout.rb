# frozen_string_literal: true

require 'json'
require_relative 'checkout_development'
require_relative 'checkout_drift'
require_relative 'checkout_git'
require_relative 'checkout_owned_worktree'
require_relative 'checkout_record'
require_relative 'checkout_validation'
require_relative 'directory_safety'
require_relative 'line_endings'
require_relative 'locations'
require_relative 'package'
require_relative 'release_checkout'

module Shaka
  module Install
    # Updates a registered checkout only from its expected origin and branch.
    class Checkout
      include DirectorySafety
      include CheckoutGit
      include CheckoutDrift
      include CheckoutDevelopment
      include CheckoutOwnedWorktree
      include CheckoutRecord
      include CheckoutValidation
      include ReleaseCheckout
      include LineEndings

      REPOSITORY = 'https://github.com/shakacode/shaka.git'
      RECORD = Locations::RECORD
      attr_reader :root, :record, :repository, :release

      # The installer's run names fresh_install, its command for these selections in the default location, and
      # skills_dir, the --skills-dir the development step checks for links into worktrees it would remove, and
      # installer, the checkout it runs from.
      def initialize(directory, repository: nil, branch: nil, release: nil, **run)
        @root = File.expand_path(directory)
        @root = File.realpath(@root) if File.directory?(@root)
        @repository = repository
        @branch = branch
        @release = release
        unknown = run.keys - %i[fresh_install skills_dir installer]
        raise ArgumentError, "Unknown checkout options: #{unknown.join(', ')}" unless unknown.empty?

        @fresh_install, @skills_dir, @installer = run.values_at(:fresh_install, :skills_dir, :installer)
      end

      def prepare(action)
        @action = action
        prepare_directory(action)
        @record = read_record
        raise ArgumentError, 'Register this installation first with bin/install' if action != :install && !@record

        select_source
        validate
      end

      def update(&)
        return check_release if release?

        refuse_line_ending_conversion(:update)
        candidate = fetch_candidate
        refuse_rewrite(candidate)
        stage(candidate, &)
        write_record(@record.merge('pending_revision' => candidate))
        advance(candidate)
      end

      def pending? = @record['pending_revision'] == revision

      def fetch_candidate
        reaching('origin') { git('fetch', '--quiet', 'origin', @branch) }
        validate
        git('rev-parse', "refs/remotes/origin/#{@branch}")
      end

      def save(targets, identity)
        data = { 'schema_version' => 1, 'directory' => @root, 'repository' => @repository,
                 'branch' => @branch, 'revision' => revision, 'targets' => targets, 'identity' => identity }
        data['release'] = @release if release?
        write_record(data)
      end

      private

      def write_record(data)
        path = File.join(@root, '.git', RECORD)
        temporary = "#{path}.#{Process.pid}"
        File.write(temporary, "#{JSON.pretty_generate(data)}\n", mode: 'wx', perm: 0o600)
        File.rename(temporary, path)
        @record = data
      ensure
        File.unlink(temporary) if temporary && File.exist?(temporary)
      end

      def prepare_directory(action)
        if action == :install
          ensure_safe_directory(@root, 'Installation directory')
          @root = File.realpath(@root)
          clone if Dir.empty?(@root)
        end
        verify_directories
      end

      def select_source
        @repository ||= recorded_source('repository') || REPOSITORY
        @release ||= recorded_source('release')
        @branch = @branch || recorded_source('branch') || default_branch
      end

      def recorded_source(key) = @record && @record[key]
      def default_branch = ('main' unless release?)

      def clone
        @repository ||= REPOSITORY
        return clone_release if release?

        @branch ||= 'main'
        reaching(@repository) do
          git('clone', *ReleaseCheckout.clone_config, '--quiet', '--no-checkout', '--branch', @branch, '--',
              @repository, @root)
        end
        refuse_line_ending_conversion(:install, like: 'clone')
        # The clone already pointed HEAD at the branch, so no branch name is parsed here.
        git('checkout', '--quiet', 'HEAD', like: 'clone')
      end
    end
  end
end
