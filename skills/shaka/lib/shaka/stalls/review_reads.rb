# frozen_string_literal: true

require 'json'

module Shaka
  class Stalls
    # Reads the activity agents leave in reviews: replies in review threads and walkthroughs. Both count as
    # comments, tagged as outside the conversation, where an alert never lives.
    module ReviewReads
      PER_PAGE = 100
      # The same bound the reply reader uses: 2,000 review comments.
      REVIEW_PAGES = 20

      # Adds the PR's review-thread comments and review bodies to its comments. Only a PR the scan judges needs
      # them. Every page read counts, even when a later page fails or the limit cuts the read short; then
      # reviewsIncomplete withholds an alert. Alerts are conversation comments, so an unread review page never
      # hides one.
      def with_review_comments(pull)
        rows, complete = review_rows(pull['number'])
        nodes = pull.dig('comments', 'nodes').to_a + rows.map { review_comment(it) } + review_bodies(pull)
        read = pull.merge('comments' => pull.fetch('comments', {}).merge('nodes' => nodes))
        complete && !pull.dig('reviews', 'pageInfo', 'hasPreviousPage') ? read : read.merge('reviewsIncomplete' => true)
      end

      private

      # Explicit pages, as the reply reader uses, since older gh releases lack --slurp. One page past the
      # limit tells exactly 2,000 comments from more.
      def review_rows(number)
        rows = []
        (1..(REVIEW_PAGES + 1)).each do |page|
          batch = review_page(number, page)
          return [rows, false] unless batch.is_a?(Array) && (page <= REVIEW_PAGES || batch.empty?)

          rows.concat(batch)
          return [rows, true] if batch.size < PER_PAGE
        end
        [rows, false]
      end

      def review_page(number, page)
        path = "repos/#{@owner}/#{@name}/pulls/#{number}/comments?per_page=#{PER_PAGE}&page=#{page}"
        out, _err, status = @runner.call(['gh', 'api', path], '')
        JSON.parse(out) if status.success?
      rescue JSON::ParserError
        nil
      end

      # A walkthrough is a review with a body and maybe no inline comments, so its body counts as a comment.
      # The newest 100 reviews are read; more than that leaves the read incomplete, since every inline reply
      # also adds a review.
      def review_bodies(pull)
        Array(pull.dig('reviews', 'nodes')).filter_map do |review|
          next if review['body'].to_s.empty? || review['submittedAt'].nil?

          review.slice('body', 'lastEditedAt', 'authorAssociation', 'author')
                .merge('createdAt' => review['submittedAt'], 'outsideConversation' => true)
        end
      end

      # The REST shape of a review comment, in the GraphQL comment shape the scan reads.
      def review_comment(comment)
        { 'body' => comment['body'], 'createdAt' => comment['created_at'], 'lastEditedAt' => comment['updated_at'],
          'authorAssociation' => comment['author_association'], 'outsideConversation' => true,
          'author' => { '__typename' => comment.dig('user', 'type') == 'Bot' ? 'Bot' : 'User',
                        'login' => comment.dig('user', 'login') } }
      end
    end
  end
end
