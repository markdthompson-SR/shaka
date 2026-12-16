# frozen_string_literal: true

require 'digest'
require 'json'
require_relative '../../skills/shaka/lib/shaka/workflow_version'
require_relative 'artifact'
require_relative 'candidate'

module ShakaRelease
  # Maintainer-only checks; a pass identifies inputs for a separate human publication decision.
  class Preflight
    REMOTE = Candidate::REMOTE

    def initialize(root:, shaka:, **inputs)
      @root = root
      @commit = inputs.fetch(:commit)
      @gem = inputs.fetch(:gem)
      @validation = inputs.fetch(:validation)
      @notes = inputs.fetch(:notes)
      # A Candidate when releasing a tagged candidate that main may have moved past.
      @candidate = inputs[:candidate]
      @shaka = shaka
    end

    def check
      check_source
      check_validation
      artifact = Artifact.new(root: @root, path: @gem).check
      version = artifact.fetch('version').tap { @candidate&.check_version(it) }
      notes = check_notes(version)
      refuse 'release tag already exists' unless git('ls-remote', '--tags', REMOTE, "refs/tags/v#{version}").empty?
      check_source
      artifact.merge('status' => 'ready_for_approval', 'commit' => @commit,
                     'validation_sha256' => @validation_digest,
                     'notes_sha256' => Digest::SHA256.hexdigest(notes), 'publication_authorized' => false)
    end

    # The body of the version's CHANGELOG.md entry, or nil when the file has no such heading.
    def self.changelog_entry(root, version)
      changelog = File.read(File.join(root, 'CHANGELOG.md'))
      changelog.split(/^## \[#{Regexp.escape(version)}\][^\n]*\n/, 2)[1]&.split(/^## |^\[[^\]]+\]:/, 2)&.first
    end

    # A clean checkout at the commit under release, which is remote main or the candidate's commit.
    def check_source
      refuse 'commit must be a full SHA matching HEAD' unless @commit.match?(/\A[0-9a-f]{40}\z/) &&
                                                              git('rev-parse', 'HEAD').strip == @commit
      refuse 'requires a clean checkout' unless git('status', '--porcelain', '--untracked-files=all').empty?
      check_index_flags
      return @candidate.check(@commit) if @candidate

      remote = git('ls-remote', '--exit-code', REMOTE, 'refs/heads/main').split
      refuse 'commit differs from remote main' unless remote == [@commit, 'refs/heads/main']
    end

    private

    def check_index_flags
      flags = git('ls-files', '-v', '-z').split("\0")
      refuse 'clear hidden index flags before preflight' unless flags.all? { |entry| entry.start_with?('H ') }
    end

    def check_validation
      bytes = File.binread(@validation)
      @validation_digest = Digest::SHA256.hexdigest(bytes)
      result = JSON.parse(bytes)
      bound = bind_validation
      refuse 'validation changed during preflight' unless File.binread(@validation) == bytes
      refuse 'validation must pass unchanged for this commit and current settings' unless
        bound['status'] == 'bound' && completed_validation?(result)
    rescue SystemCallError, JSON::ParserError, Shaka::Error => e
      refuse "validation: #{e.message}"
    end

    def bind_validation
      output, error, status = Open3.capture3(trusted_helper, 'evidence', 'bind', '--root', @root,
                                             '--head', @commit, '--ref', @commit,
                                             '--repository', 'shakacode/shaka', '--result', @validation)
      result = JSON.parse(output)
      refuse "validation helper refused binding: #{error.strip}" unless status.success?
      result
    end

    def trusted_helper
      helper = File.realpath(@shaka)
      refuse 'trusted Shaka helper must be outside the release checkout' if
        helper.start_with?("#{File.realpath(@root)}/") || !File.executable?(helper)
      helper
    end

    def completed_validation?(result)
      expected = { 'kind' => 'validation', 'command' => 'validate', 'exit_code' => 0, 'inputs_changed' => false }
      expected.all? { |key, value| result[key] == value } && result.dig('task_overrides', 'arguments') == []
    end

    def check_notes(version)
      notes = File.read(@notes)
      section = self.class.changelog_entry(@root, version)
      refuse 'notes must match the nonempty version changelog entry' unless section && !notes.strip.empty? &&
                                                                            section.strip == notes.strip
      notes
    end

    def git(*)
      output, error, status = Open3.capture3(Shaka::WorkflowVersion::GIT_ENVIRONMENT, 'git', '-C', @root, *)
      refuse "Git check failed: #{error.strip}" unless status.success?
      output
    end

    def refuse(message) = raise(Shaka::Error, message)
  end
end
