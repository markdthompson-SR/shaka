# frozen_string_literal: true

require_relative '../error'
require_relative '../review_attestation'
require_relative 'finding'

module Shaka
  # A round run with `--settings-ref` records a digest of the settings whose change supersedes its
  # review evidence. Rounds of one commit under one digest form a batch, so after those settings
  # change, such as when the installed Shaka updates mid-task, the last reviewed commit can be
  # reviewed again as a new batch instead of in a new commit or a new ledger.
  module LocalReviewLedgerSettings
    # The digest of the review under way, which its round records.
    attr_writer :settings

    # The reviewers of the batch holding round NUMBER, counted from 1, when that round is REVIEWER's
    # review of HEAD; otherwise none, since the round belongs to some other result. Each is folded as
    # ReviewAttestation.canonical folds it.
    def batch_reviewers(number, head:, reviewer:)
      round = rounds[number - 1] if number.is_a?(Integer) && number.positive?
      return [] unless round_of?(round, head, reviewer)

      key = round.values_at('head', 'settings')
      rounds.select { |other| other.values_at('head', 'settings') == key }
            .map { |other| ReviewAttestation.canonical(other['reviewer']) }
    end

    private

    def round_of?(round, head, reviewer)
      round&.fetch('head') == head && ReviewAttestation.matches?(round['reviewer'], reviewer)
    end

    def with_settings(round) = @settings ? round.merge('settings' => @settings) : round

    # Indexes of the rounds that reviewed the last head under its newest settings.
    def batch
      head = @record_head || last_head
      key = rounds.reverse.find { |round| round['head'] == head }&.values_at('head', 'settings')
      rounds.each_index.select { |index| rounds[index].values_at('head', 'settings') == key }
    end

    # Joining needs the last batch's settings; a round of an earlier batch on the commit does not block it.
    def joins?(round, head, reviewer)
      head == last_head && @settings == rounds.last['settings'] &&
        (round['settings'] != @settings || !same_reviewer?(round, reviewer))
    end

    # Whether this round starts a new batch on the last head. A record of that head reaches only its
    # newest batch, so the earlier findings must be settled first.
    def new_settings_batch?(head)
      return false unless head == last_head && @settings != rounds.last['settings']

      unless settings_rereview?(head)
        raise Error, "#{head} was reviewed under other settings; give every reviewer of a commit the same " \
                     '--settings-ref.'
      end

      unsettled = recorded_findings(head).find { |finding| finding.open? || finding.fixed? }
      raise Error, "Settle finding #{unsettled.id}, or review its fix, before a settings re-review of #{head}." if
        unsettled

      true
    end

    # One repair commit answers every finding of a round, so a fix is not validated and reviewed
    # while another of the round still waits. A maintainer decision may stay pending, and a risk or
    # nit may be documented, but a defect may not.
    def check_round_settled!
      waiting = recorded_findings(last_head).select { |finding| unsettled?(finding) }.map(&:id)
      return if waiting.empty?

      raise Error, "Finding #{waiting.join(', ')} of #{last_head[0, 7]} is unsettled; fix or settle every " \
                   'finding of the round in one repair commit before the next round.'
    end

    def unsettled?(finding)
      finding.disposition == 'open' || (finding.disposition == 'documented' && finding.kind == 'defect')
    end

    def recorded_findings(head)
      rounds.select { |round| round['head'] == head }
            .flat_map { |round| LocalReviewFinding.list(round['findings'], 'recorded finding') }
    end

    # The last reviewed commit under settings no round on it recorded. Every earlier round on it must
    # carry settings, or nothing shows they changed.
    def settings_rereview?(head)
      return false unless @settings && head == last_head

      earlier = rounds.select { |round| round['head'] == head }.map { |round| round['settings'] }
      earlier.all? && !earlier.include?(@settings)
    end
  end
end
