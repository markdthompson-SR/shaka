# frozen_string_literal: true

require_relative 'error'
require_relative 'merge_description_gate'
require_relative 'public_comments/bounded_list'

module Shaka
  # Labels a pull request with the one decision it waits on, so GitHub's PR list shows it.
  class Attention
    LABELS = { 'answer' => 'awaiting-answer', 'merge' => 'awaiting-merge-approval',
               'resume' => 'awaiting-resume' }.freeze
    QA_LABEL = 'awaiting-qa'
    QA_LABELS = LABELS.merge('qa' => QA_LABEL).freeze
    STATES = [*QA_LABELS.keys, 'none'].freeze
    COLORS = { 'awaiting-answer' => 'F9A03F', 'awaiting-merge-approval' => '8250DF',
               'awaiting-qa' => 'FBCA04', 'awaiting-resume' => '1D76DB' }.freeze
    DESCRIPTIONS = {
      'awaiting-answer' => 'Decisions for the maintainer are waiting for your answer',
      'awaiting-merge-approval' => 'Ready under Ask: merge this commit or approve it so the agent merges',
      'awaiting-qa' => 'Waiting for required approval labels on the current PR head',
      'awaiting-resume' => 'Paused with nothing to wake the agent; resume from WIP Details'
    }.freeze
    NOT_FOUND = 404
    # 403: the caller may apply labels but not create them. 422: another run created it first.
    TOLERATED_CREATE_FAILURES = [403, 422].freeze

    def initialize(github, manage_qa: false, hold: nil)
      @github = github
      @hold = hold
      @manage_qa = manage_qa.respond_to?(:call) ? manage_qa : -> { manage_qa }
    end

    def call(state:, refuse_merge: false, expected: nil, &)
      raise Error, "State must be one of: #{STATES.join(', ')}." unless STATES.include?(state)
      raise Error, 'The QA state needs required approval labels.' if state == 'qa' && !@manage_qa.call

      wanted = QA_LABELS[state]
      verify_open!(nil) if wanted && !expected

      keep_only(wanted, refuse_merge:, expected:, &)
      { 'state' => state, 'labels' => [wanted].compact }
    end

    # Drops only awaiting-answer, preserving any other attention label.
    def release_answer
      name = LABELS.fetch('answer')
      current = current_labels
      present = current.find { |label| label.casecmp?(name) }
      @github.api(path(present), method: 'DELETE', expected: Array) if present
      remaining = current.select { |label| attention?(label) && !label.casecmp?(name) }
      { 'state' => 'released', 'labels' => remaining }
    end

    def refuse_merge_wait = refuse_merge_label(current_labels)

    # Every label the PR carries now, in GitHub's order.
    def all = current_labels

    # The attention labels among names, which default to the PR's current labels.
    def current(names = all) = names.select { |name| attention?(name) }

    # Removes every attention label in one read and one pass, returning the names it deleted.
    def clear = remove_other_attention_labels(current_labels, nil)

    private

    def verify_open!(expected)
      pull = @github.state_snapshot
      raise Error, 'Pull request is not open.' unless pull['state'] == 'OPEN'
      return unless expected

      verify_expected!(pull, expected)
      @hold&.verify!(pull)
      yield pull if block_given?
    end

    def verify_expected!(pull, expected)
      head, base = pull.values_at('headRefOid', 'baseRefName')
      raise Error, 'PR head changed while preparing the merge wait; retry.' if head != expected['headRefOid']
      raise Error, 'PR base changed while preparing the merge wait; retry.' if base != expected['baseRefName']
      raise Error, 'PR became a draft while preparing the merge wait; mark it ready for review, then retry.' unless
        pull['isDraft'] == false

      MergeDescriptionGate.verify!(pull['body'])
    end

    def path(label = nil) = ["repos/#{@github.repository}/issues/#{@github.number}/labels", label].compact.join('/')

    def refuse_merge_label(current)
      raise Error, 'awaiting-merge-approval is already set; clear that wait before publishing decisions.' if
        current.any? { |name| name.casecmp?(LABELS.fetch('merge')) }
    end

    def refuse_qa_or_merge_over_answer!(current, wanted)
      return unless wanted == QA_LABEL || wanted == LABELS.fetch('merge')
      return unless @manage_qa.call && current.any? { |label| label.casecmp?(LABELS.fetch('answer')) }

      raise Error, 'Resolve awaiting-answer before waiting for QA or merge approval.'
    end

    # Deletes every other attention label, then adds the wanted one when it is missing.
    def keep_only(wanted, refuse_merge: false, expected: nil, &)
      current = current_labels
      refuse_merge_label(current) if refuse_merge
      refuse_qa_or_merge_over_answer!(current, wanted)
      missing = wanted && current.none? { |name| name.casecmp?(wanted) }
      ensure_repository_label(wanted) if missing
      verify_open!(expected, &) if expected
      remove_other_attention_labels(current, wanted)
      @github.api(path, method: 'POST', fields: { labels: [wanted] }, expected: Array) if missing
    end

    # Returns the labels it deleted. A label the maintainer configured as a merge hold is theirs to
    # remove, even when it shares an attention label's name.
    def remove_other_attention_labels(current, wanted)
      current.select { |name| attention?(name) && !name.casecmp?(wanted.to_s) && !@hold&.label([name]) }.each do |name|
        @github.api(path(name), method: 'DELETE', expected: Array)
      end
    end

    # Gives a new repository label its color and description; an existing one keeps the maintainer's.
    # Without permission to create labels, the add-label call still runs and reports GitHub's answer.
    def ensure_repository_label(label)
      @github.api("repos/#{@github.repository}/labels/#{label}")
    rescue Error => e
      raise unless e.http_status == NOT_FOUND

      create(label)
    end

    def create(label)
      fields = { name: label, color: COLORS.fetch(label), description: DESCRIPTIONS.fetch(label) }
      @github.api("repos/#{@github.repository}/labels", method: 'POST', fields: fields)
    rescue Error => e
      raise unless TOLERATED_CREATE_FAILURES.include?(e.http_status)
    end

    def current_labels
      labels = PublicComments::BoundedList.new(@github, max_pages: 10, label: 'Label list').call(path)
      raise Error, 'GitHub returned malformed labels.' unless labels.all? { |label| label['name'].is_a?(String) }

      labels.map { |label| label['name'] }
    end

    def attention?(name) = LABELS.value?(name.downcase) || (name.casecmp?(QA_LABEL) && @manage_qa.call)
  end
end
