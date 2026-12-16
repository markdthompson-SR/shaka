# frozen_string_literal: true

require_relative '../error'
require_relative '../pending_review'
require_relative '../public_comments/bounded_list'
require_relative '../walkthrough/notes'

module Shaka
  # Posts a walkthrough review with its inline notes and confirms GitHub kept every note.
  module WalkthroughNotePosting
    # Deletes an inline review comment. GitHub answers with 204 and no body, so there is no JSON to read;
    # --include keeps the headers that name the permission a refusal wanted.
    def delete_comment(id)
      capture(['gh', 'api', "repos/#{@repository}/pulls/comments/#{positive_integer(id)}", '-X', 'DELETE', '--include'])
    end

    RESOLUTION_QUERY = <<~GRAPHQL
      query($owner: String!, $name: String!, $number: Int!) {
        repository(owner: $owner, name: $name) {
          pullRequest(number: $number) {
            baseRefName
            baseRef { refUpdateRule { requiresConversationResolution } }
          }
        }
      }
    GRAPHQL

    private

    # GitHub refuses the whole review when one note's lines are outside the diff, so nothing is posted.
    # Without `submit`, the review stays pending, visible only to this account, until it is submitted.
    def create_walkthrough(head, body, notes, submit: true)
      fields = { commit_id: head, body: body }
      fields = { event: 'COMMENT' }.merge(fields) if submit
      return post_review(fields) if notes.empty?

      refuse_blocking_notes
      post_with_notes(fields, notes)
    end

    def post_review(fields)
      api(reviews_path, method: 'POST', fields:)
    rescue Error
      refuse_pending_review
      raise
    end

    def post_with_notes(fields, notes)
      api(reviews_path, method: 'POST', fields: fields.merge(comments: notes))
    rescue Error => e
      refuse_pending_review
      raise Error, "#{e.message} GitHub refuses the whole review when a note sits on lines the diff " \
                   "does not show; check #{notes.map { |note| Walkthrough::Notes.location(note) }.join(', ')}."
    end

    # GitHub allows one pending review per person, so this account's unsubmitted review refuses the
    # walkthrough. Looking only after a refusal keeps a normal publication to its usual requests.
    # A walkthrough an earlier run left pending passed checks for a head that may have moved, so it is
    # deleted and published again rather than submitted.
    def refuse_pending_review
      review = own_pending_review
      return unless review
      raise Error, PendingReview::MESSAGE unless WalkthroughText.rendered?(review['body'].to_s)

      raise Error, "Review #{review['id']} is pending and looks like a walkthrough. If an earlier run left it, " \
                   'delete it on the pull request and publish the walkthrough again rather than submit it; if it ' \
                   'is your own draft, submit or discard it.'
    end

    # A failed lookup leaves GitHub's own refusal as the report.
    def own_pending_review
      reviews = PublicComments::BoundedList.new(self, max_pages: 5, label: 'Review listing').call(reviews_path)
      PendingReview.find(reviews, viewer)
    rescue Error
      nil
    end

    # The current notes stay open until a newer walkthrough, so they would block such a merge.
    def refuse_blocking_notes
      owner, name = @repository.split('/')
      pull = graphql(RESOLUTION_QUERY, { owner:, name:, number: @number }).dig('repository', 'pullRequest')
      branch = pull['baseRefName'] if pull.is_a?(Hash)
      raise Error, 'GitHub did not report the pull request base branch.' unless branch.is_a?(String)
      return unless pull.dig('baseRef', 'refUpdateRule', 'requiresConversationResolution') ||
                    branch_rules(branch).any? { |rule| resolution_rule?(rule) }

      raise Error, "#{branch} requires conversation resolution before merging; publish the walkthrough without notes."
    end

    def resolution_rule?(rule)
      rule.is_a?(Hash) && rule['type'] == 'pull_request' &&
        rule.dig('parameters', 'required_review_thread_resolution') == true
    end

    def verify_notes(id, notes)
      return if notes.empty?

      stored = Walkthrough::Notes.stored(self, "#{reviews_path}/#{id}").map { |note| note.values_at('path', 'body') }
      return if stored.sort == notes.map { |note| note.values_at('path', 'body') }.sort

      raise Error, "Published walkthrough review #{id} did not keep its #{notes.size} notes."
    end
  end
end
