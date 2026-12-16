# frozen_string_literal: true

require_relative '../../skills/shaka/lib/shaka/install/version'
require_relative '../../skills/shaka/lib/shaka/workflow_version'
require_relative 'shell'

module ShakaRelease
  # A tested release candidate: an annotated vVERSION.rc.N tag on a commit that remote main contains.
  # Releasing it publishes the tested commit, so main can keep taking merges while it is tested.
  class Candidate
    include Shell

    NAME = /\Av(?<version>\d+\.\d+\.\d+)\.rc\.[1-9]\d*\z/
    REMOTE = 'https://github.com/shakacode/shaka.git'

    attr_reader :name

    # The newest annotated vVERSION.rc.N tag on the remote that names this checkout's commit, where
    # VERSION is the checkout's version, read without running its code.
    def self.find(root:, commit:)
      version = Shaka::Install::Version.read(File.join(root, 'skills/shaka/lib/shaka/version.rb'))
      new(root:, name: "v#{version}.rc.1").tags_naming(commit, version).max_by { it.name[/\d+\z/].to_i } ||
        raise(Shaka::Error, "no annotated v#{version}.rc.N tag names #{commit}; tag the candidate, push the tag, " \
                            'and rerun')
    rescue ArgumentError => e
      raise Shaka::Error, "checkout version: #{e.message}"
    end

    def initialize(root:, name:, env: {})
      refuse "candidate #{name.inspect} must be named vX.Y.Z.rc.N" unless name.is_a?(String) && name.match?(NAME)
      @root = root
      @name = name
      # Clears inherited repository overrides, as preflight does, so Git reads only this checkout.
      @env = env.merge(Shaka::WorkflowVersion::GIT_ENVIRONMENT)
    end

    def version = @name[NAME, :version]

    def check_version(version)
      refuse "candidate #{@name} does not match version #{version}" unless self.version == version
    end

    # The tag must name the commit, and remote main must contain that commit. Without `fetch`, a
    # remote main commit this checkout lacks is refused instead of fetched, so the check writes nothing.
    def check(commit, fetch: true)
      tagged = remote_tag(@name)
      refuse "remote candidate tag #{@name} is missing or not annotated" unless tagged
      refuse "candidate tag #{@name} names #{tagged}, not #{commit}" unless tagged == commit
      # A shallow history can hide the path from the candidate to main's tip.
      refuse 'the release checkout is shallow; run git fetch --unshallow and rerun' if
        git('rev-parse', '--is-shallow-repository').strip == 'true'
      refuse "candidate #{@name} is not on remote main" unless
        git?('merge-base', '--is-ancestor', commit, main_tip(fetch))
    end

    # The commit an annotated tag on the remote names, or nil when there is no such annotated tag.
    def remote_tag(name)
      refs = git('ls-remote', REMOTE, "refs/tags/#{name}", "refs/tags/#{name}^{}").lines.to_h { it.split.reverse }
      refs["refs/tags/#{name}^{}"]
    end

    # Candidates of a version whose annotated remote tag names the commit, as Candidates.
    def tags_naming(commit, version)
      git('ls-remote', REMOTE, "refs/tags/v#{version}.rc.*").lines.filter_map do |line|
        sha, ref = line.split
        name = ref[%r{\Arefs/tags/(.+)\^\{\}\z}, 1]
        Candidate.new(root: @root, name:) if sha == commit && name&.match?(NAME)
      end
    end

    private

    # Remote main's commit, read from the row named exactly refs/heads/main so no other ref ending in
    # main stands in for it. A merge that landed after this checkout last fetched is fetched by its
    # commit, without touching the checkout's files, branches, or FETCH_HEAD.
    def main_tip(fetch)
      rows = git('ls-remote', '--exit-code', REMOTE, 'refs/heads/main').lines.map(&:split)
      main = rows.find { it.last == 'refs/heads/main' }&.first || refuse('remote main is missing')
      return main if git?('rev-parse', '--verify', '--quiet', "#{main}^{commit}")

      refuse 'remote main is not in this checkout; fetch main and rerun' unless fetch
      git('fetch', '--quiet', '--no-tags', '--no-write-fetch-head', REMOTE, main)
      main
    end

    def git(*) = run!(@env, 'git', '-C', @root, *)
    def git?(*) = system(@env, 'git', '-C', @root, *, out: File::NULL, err: File::NULL)
  end
end
