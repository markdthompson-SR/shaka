# frozen_string_literal: true

require_relative 'candidate'
require_relative 'preflight'
require_relative 'shell'

module ShakaRelease
  # The annotated vVERSION tag on shakacode/shaka, read and pushed from the release checkout.
  class ReleaseTag
    include Shell

    # `candidate` is the approved vVERSION.rc.N tag name, or nil for a release of main's tip.
    def initialize(root:, commit:, version:, candidate: nil, env: {})
      @root = root
      @commit = commit
      @name = "v#{version}"
      @candidate = Candidate.new(root:, name: candidate, env:) if candidate
      # Clears inherited repository overrides, as preflight does, so Git reads only this checkout.
      @env = env.merge(Shaka::WorkflowVersion::GIT_ENVIRONMENT)
    end

    # The commit the remote annotated tag names, or nil when it does not exist.
    def remote
      output = git('ls-remote', Preflight::REMOTE, "refs/tags/#{@name}", "refs/tags/#{@name}^{}")
      refs = output.lines.to_h { it.split.reverse }
      return nil unless refs["refs/tags/#{@name}"]

      # Only an annotated tag has a peeled ^{} line.
      refs["refs/tags/#{@name}^{}"] || refuse("remote tag #{@name} is not annotated; prepare a new version")
    end

    # The tag is the first step users can see, so the approved commit must still be main, or the
    # commit the approved candidate tag names on main, and a local tag of the same name must not
    # point elsewhere. Dry runs check this too, with `fetch: false` so they write nothing.
    def check_source(fetch: true)
      check_main(fetch)
      refuse "local tag #{@name} points at another commit; delete it and rerun" unless [nil, @commit].include?(local)
      refuse "local tag #{@name} is not annotated; delete it and rerun" if local && !annotated?
      refuse 'the approved commit is not in this checkout; fetch main and rerun' unless
        system(@env, 'git', '-C', @root, 'rev-parse', '--verify', '--quiet', "#{@commit}^{commit}", out: File::NULL)
    end

    def push
      check_source # again, just before the push, to narrow the window since the first check
      git('tag', '-a', @name, @commit, '-m', "Release shaka #{@name.delete_prefix('v')}") unless local
      # push.followTags could otherwise publish other local tags alongside this one.
      git('push', '--no-follow-tags', Preflight::REMOTE, "refs/tags/#{@name}")
      # A push URL rewrite could send the tag elsewhere; read it back before anything depends on it.
      refuse "the pushed tag #{@name} is not on #{Preflight::REMOTE}; check url.*.pushInsteadOf" unless
        remote == @commit
    end

    private

    def check_main(fetch)
      return @candidate.check(@commit, fetch:) if @candidate

      main = git('ls-remote', '--exit-code', Preflight::REMOTE, 'refs/heads/main').lines.map(&:split)
      refuse 'remote main moved after approval; prepare and approve again' unless
        main.include?([@commit, 'refs/heads/main'])
    end

    def local
      return nil unless system(@env, 'git', '-C', @root, 'rev-parse', '--verify', '--quiet', "refs/tags/#{@name}",
                               out: File::NULL)

      git('rev-parse', '--verify', "refs/tags/#{@name}^{commit}").strip
    rescue Shaka::Error
      refuse "local tag #{@name} does not name a commit; delete it and rerun"
    end

    def annotated? = git('for-each-ref', '--format=%(objecttype)', "refs/tags/#{@name}").strip == 'tag'

    def git(*) = run!(@env, 'git', '-C', @root, *)
  end
end
