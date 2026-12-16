# frozen_string_literal: true

require 'json'
require 'open3'
require 'optparse'
require_relative 'error'
require_relative 'graphql_refusal'

module Shaka
  # Reports the repository facts Shaka confirms before acting on it: name, owner, visibility, and default
  # branch, in the shape `gh repo view --json` prints. It runs `gh repo view`, and only when GitHub refuses
  # GraphQL, as Claude Code cloud sessions do, reads the same facts over REST from github.com, the host that refused.
  module RepoView
    USAGE = 'Usage: shaka repo view OWNER/REPO'
    # The owner may not start with a hyphen, so gh cannot read the name as an option.
    REPOSITORY = %r{\A[A-Za-z0-9][\w-]*/(?!\.{1,2}\z)[\w.-]+\z}
    FIELDS = 'nameWithOwner,owner,visibility,defaultBranchRef'

    module_function

    def run(arguments, runner: ->(argv, stdin_data:) { Open3.capture3(*argv, stdin_data:) })
      return 0 if help?(arguments)

      puts JSON.generate(view(repository(arguments), runner))
      0
    rescue OptionParser::ParseError, Error => e
      warn "shaka repo view: #{e.message.gsub(/[\r\n]+/, ' ')}"
      1
    end

    def view(repository, runner)
      argv = ['gh', 'repo', 'view', repository, '--json', FIELDS]
      stdout, stderr, status = runner.call(argv, stdin_data: '')
      return facts(parsed(stdout)&.then { |repo| over_graphql(repo) }, 'graphql') if status.success?
      raise Error.from_gh("gh repo view failed (exit #{status.exitstatus}): #{reason(stderr)}", stderr) unless
        GraphqlRefused.refusal?(stderr)

      over_rest(repository, runner)
    end

    def over_rest(repository, runner)
      # The refusal names api.github.com, so the REST read goes to the same host, as Doctor's does.
      stdout, stderr, status = runner.call(['gh', 'api', '--hostname', 'github.com', "repos/#{repository}"],
                                           stdin_data: '')
      unless status.success?
        raise Error.from_gh('GitHub refused GraphQL, and reading the repository over REST failed (exit ' \
                            "#{status.exitstatus}): #{reason(stderr)}", stderr)
      end

      repo = parsed(stdout)
      facts(repo && { 'nameWithOwner' => repo['full_name'], 'owner' => repo['owner']&.slice('login'),
                      'visibility' => repo['visibility']&.upcase,
                      'defaultBranchRef' => { 'name' => repo['default_branch'] } }, 'rest')
    end

    def over_graphql(repo)
      repo.slice('nameWithOwner', 'visibility', 'defaultBranchRef').merge('owner' => repo['owner']&.slice('login'))
    end

    # A fact GitHub left out is refused rather than reported as empty, because each one gates publication.
    def facts(repo, route)
      values = repo && [repo['nameWithOwner'], repo.dig('owner', 'login'), repo['visibility'],
                        repo.dig('defaultBranchRef', 'name')]
      unless values&.all? { |value| value.is_a?(String) && !value.empty? }
        raise Error, 'GitHub did not report the name, owner, visibility, and default branch.'
      end

      repo.merge('readOver' => route)
    end

    def parsed(stdout)
      value = JSON.parse(stdout)
      value if value.is_a?(Hash)
    rescue JSON::ParserError
      nil
    end

    def reason(stderr) = stderr.to_s.split.join(' ')[0, 500]

    def repository(arguments)
      name = arguments.first
      return name if arguments.length == 1 && name.ascii_only? && name.match?(REPOSITORY)

      raise Error, 'Expected one OWNER/REPO argument.'
    end

    def help?(arguments)
      help = false
      OptionParser.new do |flags|
        flags.banner = USAGE
        flags.on('-h', '--help') do
          puts flags
          help = true
        end
      end.parse!(arguments)
      help
    end
  end
end
