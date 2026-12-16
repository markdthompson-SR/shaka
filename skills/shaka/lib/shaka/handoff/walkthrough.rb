# frozen_string_literal: true

require_relative '../decision_labels'
require_relative '../pending_review'
require_relative '../public_comments/bounded_list'
require_relative '../publication/publishing'
require_relative '../walkthrough/history'
require_relative '../repository_config/walkthrough_schema'

module Shaka
  # Adds the walkthrough fact to the handoff report.
  class Handoff
    # Finds the commit the current walkthrough explains, counting only evidence this account controls.
    class Walkthrough
      def initialize(github)
        @github = github
      end

      # Superseded walkthroughs are wrapped in a pointer, so only the current one still renders as a
      # walkthrough. Only this account's reviews count, so a commenter's copy cannot change what is owed.
      def revision
        current = reviews.reverse.find { |review| own_walkthrough?(review) }
        current && bound_revision(current)
      end

      def pending? = !PendingReview.find(reviews, account).nil?

      # Any walkthrough this account published, bound to its commit or not, makes later heads owe one.
      def published? = reviews.any? { |review| own_walkthrough?(review) }

      def account = @account ||= @github.viewer_login

      private

      def own_walkthrough?(review)
        review.dig('user', 'login') == account && review['state'] == 'COMMENTED' &&
          WalkthroughText.rendered?(review['body'].to_s)
      end

      def reviews
        path = "repos/#{@github.repository}/pulls/#{@github.number}/reviews"
        @reviews ||= PublicComments::BoundedList.new(@github, max_pages: 5, label: 'Review listing').call(path)
      end

      # GitHub binds a review to its commit; the footer is editable text, so it only counts when it agrees.
      def bound_revision(review)
        commit = review['commit_id']
        commit if commit.is_a?(String) && WalkthroughText.revision(review['body']) == commit
      end
    end

    # Reports whether the walkthrough explains the live head, and whether a missing or older one is owed.
    module WalkthroughFact
      private

      # Without one, a walkthrough is owed only when the repository publishes one on every PR or this
      # account recorded a request; an earlier walkthrough makes every later head owe one too.
      def walkthrough_fact(live)
        revision = walkthrough_reader.revision
        unless revision
          return unless walkthrough_due?
          return owe('no walkthrough', 'Publish a walkthrough before handing off this PR.') if readiness_wait?

          return note('no walkthrough', 'No walkthrough yet; one is required before merge.')
        end
        return "walkthrough #{revision[0, SHORT]}" if revision == live

        fact = "walkthrough #{revision[0, SHORT]}"
        return note(fact, "The walkthrough explains #{revision}; publish one after the decisions.") if deciding?

        owe(fact, "The walkthrough explains #{revision}; publish one for #{live}.")
      end

      # An answer may change the code, so the next walkthrough waits for the decisions the description lists,
      # as its links line says, or for an unsubmitted review GitHub would refuse it beside.
      # The label can drift from that list, and a merge request never waits.
      def deciding?
        return false if readiness_wait?
        return true if walkthrough_reader.pending?

        body = @github.api("repos/#{@github.repository}/pulls/#{@github.number}")['body'].to_s
        DecisionLabels.asks_for_decisions?(Publishing.managed_region(body.gsub("\r\n", "\n")).to_s)
      end

      def walkthrough_reader = @walkthrough_reader ||= Walkthrough.new(@github)

      def walkthrough_due?
        WalkthroughDue.new(@github, publish: @walkthrough_publish, reader: walkthrough_reader).due?
      end

      # The unsubmitted review is visible only to its author, so the PR waits on that person's answer
      # even when something would wake the agent.
      def pending_review_fact
        fact = 'unsubmitted review'
        asking = @labels.map(&:downcase) == ['awaiting-answer']
        return note("awaiting-answer for #{fact}", PendingReview::MESSAGE) if asking

        owe(fact, "Ask in the description's decisions, which sets awaiting-answer: #{PendingReview::MESSAGE} " \
                  'Run `attention --state answer` first when awaiting-merge-approval is set.')
      end
    end

    include WalkthroughFact
  end
end

require_relative '../walkthrough/due'
