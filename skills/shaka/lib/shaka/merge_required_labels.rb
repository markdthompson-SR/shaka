# frozen_string_literal: true

require 'time'
require 'uri'
require_relative 'merge_approval_label'
require_relative 'merge_target'

module Shaka
  # A required label is an approval of the most recent update to the PR's head branch.
  class MergeRequiredLabels
    Proof = Data.define(:events, :activity)
    REPOSITORY = %r{\A[\w-]+/(?!\.{1,2}\z)[\w.-]+\z}

    def initialize(github, labels)
      @github = github
      @labels = labels
    end

    def verify_and_refresh!(pull, consent: nil)
      missing, proof = evidence(pull)
      refuse_pending!(missing)
      yield
      fresh = @github.snapshot
      MergeTarget.verify_same_branch!(pull, fresh)
      current = verify_current!(fresh, proof)
      consent&.present!(fresh)
      consent&.confirm_event!(current[MergeApprovalLabel::NAME])
      fresh
    end

    def handoff(pull)
      missing, proof = evidence(pull)
      return { 'requiredLabelsPending' => missing } unless missing.empty?

      block_given? ? yield(proof) : verify_current!(pull, proof)
      {}
    rescue Error => e
      { 'requiredLabelsPending' => @labels, 'requiredLabelsUnavailable' => e.message }
    end

    # Confirms a verified label still appears in a newer PR snapshot.
    def unapplied_labels(pull) = @labels - present_labels(pull)

    # GitHub binds the action to the head. Label presence and event history need separate reads.
    def verify_current!(pull, proof)
      refuse_pending!(unapplied_labels(pull))
      latest = label_changes
      refuse_pending!(@labels.reject { |label| proof.events[label.downcase] == latest[label.downcase] })
      refuse_pending!(@labels - writer_approvals(@labels, latest, verified_push_time(pull, proof)))
      latest
    end

    private

    def verified_push_time(pull, proof)
      activity, pushed_at = head_activity(pull)
      return pushed_at if activity == proof.activity

      raise Error, 'GitHub branch activity changed; retry.'
    end

    def refuse_pending!(missing)
      return if missing.empty?

      raise Error, "Waiting for required labels (merge.required_labels): #{missing.join(', ')}. " \
                   'A person with write access adds each label after the current head was pushed.'
    end

    def evidence(pull)
      labels = present_labels(pull)
      labels.empty? ? [@labels, nil] : approved_labels(pull, labels)
    rescue Error => e
      raise Error, "Cannot verify required labels (#{@labels.join(', ')}): #{e.message}"
    end

    def present_labels(pull)
      names = MergeHold.new.names(pull).map(&:downcase)
      @labels.select { |label| names.include?(label.downcase) }
    end

    def approved_labels(pull, present)
      latest = label_changes
      activity, pushed_at = head_activity(pull)
      approved = writer_approvals(present, latest, pushed_at)
      return [@labels - approved, nil] unless approved.size == @labels.size

      current = label_changes
      missing = approved.reject { |label| latest[label.downcase] == current[label.downcase] }
      [missing, Proof.new(events: current, activity:)]
    end

    def writer_approvals(present, latest, pushed_at)
      actors = present.to_h { |label| [label, approver(latest[label.downcase], pushed_at)] }.compact
      permissions = PublicComments::Writers.new(@github).permissions(actors.values, rest_only: true)
      actors.filter_map do |label, actor|
        permission = permissions[actor]
        raise Error, "GitHub did not provide collaborator permission for #{actor}." if permission == 'unavailable'

        label if MergeApprovalLabel::WRITER_PERMISSIONS.include?(permission)
      end
    end

    def approver(event, pushed_at)
      return unless event && event['event'] == 'labeled'

      added_at = timestamp(event['created_at'])
      Hash.try_convert(event['actor'])&.fetch('login', nil) if added_at && added_at > pushed_at
    end

    def label_changes = MergeApprovalLabel.latest_changes(@github)

    # Use GitHub's branch activity timestamp. A commit's author or committer can set its date.
    # Inspect only the latest event so a push back to a previously approved SHA also needs approval.
    def head_activity(pull)
      repository, ref = head_source(pull)
      query = URI.encode_www_form(ref:, direction: 'desc', per_page: 1)
      event = @github.api_list("repos/#{repository}/activity?#{query}").first
      time = timestamp(event['timestamp']) if event.is_a?(Hash)
      return [event, time] if time && event.values_at('ref', 'after') == [ref, pull['headRefOid']]

      raise Error, 'GitHub did not return branch activity for the current PR head. Retry after it appears.'
    end

    def head_source(pull)
      repository = Hash.try_convert(pull['headRepository'])&.fetch('nameWithOwner', nil)
      branch = pull['headRefName']
      unless repository.is_a?(String) && repository.match?(REPOSITORY) && branch.is_a?(String) && !branch.empty?
        raise Error, 'GitHub did not name the PR head repository and branch.'
      end

      [repository, "refs/heads/#{branch}"]
    end

    def timestamp(value)
      Time.iso8601(value) if value.is_a?(String)
    rescue ArgumentError
      nil
    end
  end
end
