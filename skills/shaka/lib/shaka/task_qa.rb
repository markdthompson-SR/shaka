# frozen_string_literal: true

require_relative 'attention'
require_relative 'configuration'
require_relative 'defaults'
require_relative 'error'
require_relative 'labels'
require_relative 'merge_hold'

module Shaka
  # Stores the task's decision in the base repository, where applying PR labels grants no write access.
  class TaskQa
    ISSUE_LABEL = Labels::QA_REQUIRED
    DEFAULT_APPROVALS = Defaults.fetch('runtime', 'qa_approval_labels')
    COMMIT = /\A[0-9a-f]{40}\z/

    def self.approval_names(root:, ref:, hold: nil)
      labels = Configuration.team_required_labels(root:, ref:)
      labels = DEFAULT_APPROVALS if labels.empty?
      reserved = [Attention::QA_LABEL, *labels]
      team = MergeHold.new(Configuration.team_hold_labels(root:, ref:))
      conflict = team.label(reserved) || hold&.label(reserved)
      raise Error, "Selected hold label #{conflict.inspect} conflicts with the task’s QA labels." if conflict

      labels
    end

    def initialize(github)
      @github = github
      @name = "shaka/qa-required/#{github.number}/decision"
      @ref = "refs/#{@name}"
      @database = "repos/#{github.repository}/git"
    end

    def required?
      # A successful empty match establishes absence. An access error, including 404, does not.
      matches = @github.api_list("#{@database}/matching-refs/#{@name}")
      unless matches.all? { |entry| entry.is_a?(Hash) && entry['ref'].is_a?(String) }
        raise Error, 'GitHub did not provide valid QA record matches.'
      end

      record = matches.find { |entry| entry['ref'] == @ref }
      record ? verify_record!(record) : false
    rescue Error => e
      raise Error, "Cannot read the QA decision record: #{e.message}"
    end

    def record!(head)
      raise Error, 'Pass the full current PR SHA with --head.' unless COMMIT.match?(head.to_s)

      pull = @github.api("repos/#{@github.repository}/pulls/#{@github.number}")
      unless pull['state'] == 'open' && pull.dig('head', 'sha') == head
        raise Error, 'PR is closed or its head changed. Confirm the task decision on the current PR.'
      end

      create_record(pull.dig('base', 'sha')) unless required?
      raise Error, 'GitHub did not confirm the QA record. Verify it before stopping.' unless required?

      { 'qaRequired' => true, 'head' => head }
    end

    # Without an authoritative hold policy, leave any existing QA wait in place.
    def manages_attention?(hold:)
      hold && !hold.label([Attention::QA_LABEL]) && required?
    rescue Error
      false
    end

    private

    def create_record(base)
      raise Error, 'GitHub did not name the PR base commit.' unless COMMIT.match?(base.to_s)

      @github.api("#{@database}/refs", method: 'POST', fields: { ref: @ref, sha: base })
    rescue Error => e
      raise Error, 'Recording task QA requires repository Contents write access.' if e.http_status == 403

      # A concurrent recorder may have created the ref. The caller checks the exact live ref.
      raise unless [409, 422].include?(e.http_status)
    end

    def verify_record!(record)
      object = Hash.try_convert(record['object'])
      return true if object && object['type'] == 'commit' && COMMIT.match?(object['sha'].to_s)

      raise Error, 'GitHub returned an invalid QA record.'
    end
  end
end
