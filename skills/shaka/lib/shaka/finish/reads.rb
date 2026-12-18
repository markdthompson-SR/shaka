# frozen_string_literal: true

require 'json'
require 'open3'
require_relative '../branch_head/destination'
require_relative '../error'
require_relative '../finish'
require_relative '../github'
require_relative '../merge_required_labels'
require_relative '../opening_publication'
require_relative '../publication/feature_guard'
require_relative '../task_qa'

module Shaka
  class Finish
    # Reads PR metadata via GraphQL directly instead of `gh pr view --json`, whose field allowlist
    # lags behind GitHub's schema on older gh versions such as Ubuntu 24.04's gh 2.45.0.
    PULL_QUERY = <<~GRAPHQL
      query($owner: String!, $name: String!, $number: Int!) {
        repository(owner: $owner, name: $name) {
          pullRequest(number: $number) {
            number url state headRefName headRefOid baseRefName baseRefOid
            headRepository { name } headRepositoryOwner { login }
            isCrossRepository isDraft body changedFiles
            labels(first: 100) { nodes { name } }
            closingIssuesReferences(first: 100) { nodes { number url } }
          }
        }
      }
    GRAPHQL

    # Marks the checks that come from the packaged evidence workflow, config/shaka-evidence.yml.
    module EvidenceRuns
      JOB = 'shaka-evidence'
      RUNS = 'actions/workflows/shaka-evidence.yml/runs?event=pull_request_target&per_page=100'

      private

      # Another workflow or CI system can use the job's name, so GitHub's list of this workflow's runs decides.
      # Unreadable runs stay unmarked, which only makes a reread ask for a refresh.
      def mark_evidence_runs(checks, head)
        return checks if checks.none? { |row| row['name'] == JOB }

        ids = evidence_run_ids(head)
        checks.map do |row|
          row['name'] == JOB && ids.include?(run_id(row['link'])) ? row.merge('evidence_run' => true) : row
        end
      end

      def evidence_run_ids(head)
        listed = gh_json(['gh', 'api', "repos/#{@repository}/#{RUNS}&head_sha=#{head}"], 'the evidence runs')
        Array(listed['workflow_runs']).map { |run| run['id'].to_s }
      rescue Error, JSON::ParserError
        []
      end

      def run_id(link) = link[%r{\Ahttps://github\.com/#{Regexp.escape(@repository)}/actions/runs/(\d+)/}i, 1]
    end

    # What a finish plan reads: the live PR, its head's hosted checks, the repository's default branch through gh,
    # and the merge base from the checkout.
    class Reads
      include EvidenceRuns

      # `runner` takes (argv, stdin_data:) like GitHub's.
      def initialize(repository, runner)
        @repository = repository
        @runner = runner
      end

      def pull(number)
        what = "#{@repository}##{number}"
        response = gh_json(%w[gh api graphql --method POST --input -], what, stdin_data: pull_payload(number))
        pull = extract_pull(response, what)
        # Later publication commands use the same gh host, so a PR from any other host stops the finish here.
        expected = "https://github.com/#{@repository}/pull/#{number}"
        raise Error, "GitHub returned #{pull['url']}, not #{expected}." unless pull['url'].to_s.casecmp?(expected)

        normalize_pull(pull)
      end

      # Nil when unreadable, which only makes the fixes report-only; the rest of the plan does not need it.
      def default_branch
        gh_json(['gh', 'repo', 'view', @repository, '--json', 'defaultBranchRef'], "#{@repository}'s default branch")
          .dig('defaultBranchRef', 'name')
      rescue Error, JSON::ParserError
        nil
      end

      # The head's hosted checks, and whether the PR changes Shaka's settings, which `description` refuses: a
      # finish must know before an optional step publishes anything.
      def head_facts(pull)
        head = pull['headRefOid']
        github = GitHub.new(@repository, pull['number'], runner: @runner)
        paths = FeaturePublication.paths(github, { 'changed_files' => pull['changedFiles'] })
        settings = paths.any? { |path| Configuration::FeatureGuard.configuration?(path) }
        [mark_evidence_runs(github.rest_checks(head), head), settings]
      end

      def qa_state(pull, root:, ref:)
        github = GitHub.new(@repository, pull['number'], runner: @runner)
        required = TaskQa.new(github).required?
        return { 'qaRequired' => false } unless required

        { 'qaRequired' => true }.merge(qa_approval(github, pull, root:, ref:))
      rescue Error, SystemCallError => e
        { 'qaRequired' => required, 'requiredLabelsUnavailable' => e.message }.compact
      end

      # Nil when the checkout lacks either commit, so a reread can ask for a fetch instead of guessing.
      def self.merge_base(root, pull)
        heads = pull.values_at('headRefOid', 'baseRefOid')
        return unless heads.all? { |sha| sha.to_s.match?(BranchHead::Destination::SHA) }

        env, git = BranchHead::Destination.runtime(root)
        output, _error, status = Open3.capture3(env, git, '-C', root, 'merge-base', *heads)
        output.strip if status.success?
      rescue Error
        nil
      end

      private

      def qa_approval(github, pull, root:, ref:)
        raise Error, 'Pass --ref with the trusted default-branch commit to verify QA.' unless
          TaskQa::COMMIT.match?(ref.to_s)

        snapshot = github.rest_snapshot
        target = %w[state headRefOid baseRefName]
        unless snapshot.values_at(*target) == pull.values_at(*target)
          raise Error, 'The pull request changed during the QA check. Reread the finish plan.'
        end

        names = qa_approval_names(root, ref)
        MergeRequiredLabels.new(github, names).handoff(snapshot)
      end

      def qa_approval_names(root, ref)
        OpeningPublication.with_safe_path(root:, select_gh: false) do
          seam, _source, kind = Configuration.resolve_source(root:, ref:, allow_missing: true,
                                                             candidate_commands: false)
          TaskQa.approval_names(root:, ref:, hold: MergeHold.for_source(seam, kind))
        end
      end

      def pull_payload(number)
        owner, name = @repository.split('/', 2)
        JSON.generate(query: PULL_QUERY, variables: { owner:, name:, number: number.to_i })
      end

      def extract_pull(response, what)
        raise Error, "Cannot read #{what}: GitHub returned an unexpected response." unless response.is_a?(Hash)

        errors = graphql_errors(response)
        raise Error, "Cannot read #{what}: #{errors}" if errors

        pull = pull_node(response)
        return pull if pull.is_a?(Hash)

        raise Error, "Cannot read #{what}: GitHub did not return the pull request."
      end

      def pull_node(response)
        data = response['data']
        repo = data['repository'] if data.is_a?(Hash)
        repo['pullRequest'] if repo.is_a?(Hash)
      end

      def graphql_errors(response)
        errors = response['errors']
        return if errors.nil? || errors == []

        messages = Array(errors).filter_map { |entry| entry['message'] if entry.is_a?(Hash) }
        messages.empty? ? 'GraphQL request failed.' : messages.join('; ')
      end

      def normalize_pull(pull)
        pull.merge('labels' => connection_nodes(pull['labels']),
                   'closingIssuesReferences' => connection_nodes(pull['closingIssuesReferences']))
      end

      def connection_nodes(value) = Array(value.is_a?(Hash) ? value['nodes'] : value).grep(Hash)

      def gh_json(argv, what, stdin_data: '')
        output, error, status = @runner.call(argv, stdin_data:)
        raise Error, "Cannot read #{what}: #{error.strip}" unless status.success?

        JSON.parse(output)
      end
    end
  end
end
