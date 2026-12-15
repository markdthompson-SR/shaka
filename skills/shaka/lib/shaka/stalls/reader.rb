# frozen_string_literal: true

require 'json'
require_relative '../error'
require_relative 'review_reads'

module Shaka
  class Stalls
    # Reads every open PR with the fields the scan needs, and each PR's whole comment history, so an older
    # agent comment edited recently is never out of sight.
    class Reader
      include ReviewReads

      PAGE = 25
      COMMENT_FIELDS = 'body createdAt lastEditedAt authorAssociation viewerDidAuthor author { __typename login }'
      CHECK_FIELDS = 'state contexts(first: 100) { pageInfo { hasNextPage } ' \
                     'nodes { ... on CheckRun { status } ... on StatusContext { state } } }'
      PULLS = <<~GRAPHQL.freeze
        query($owner: String!, $name: String!, $after: String) {
          repository(owner: $owner, name: $name) {
            pullRequests(states: OPEN, first: #{PAGE}, after: $after) {
              pageInfo { hasNextPage endCursor }
              nodes {
                number url isCrossRepository body createdAt lastEditedAt editor { __typename }
                commits(last: 1) { nodes { commit { committedDate statusCheckRollup { #{CHECK_FIELDS} } } } }
                comments(last: 100) { pageInfo { hasPreviousPage startCursor } nodes { #{COMMENT_FIELDS} } }
                reviews(last: 100) {
                  pageInfo { hasPreviousPage }
                  nodes { body submittedAt lastEditedAt authorAssociation author { __typename login } }
                }
              }
            }
          }
        }
      GRAPHQL
      COMMENTS = <<~GRAPHQL.freeze
        query($owner: String!, $name: String!, $number: Int!, $before: String) {
          repository(owner: $owner, name: $name) {
            pullRequest(number: $number) {
              comments(last: 100, before: $before) {
                pageInfo { hasPreviousPage startCursor } nodes { #{COMMENT_FIELDS} }
              }
            }
          }
        }
      GRAPHQL

      def initialize(repository, runner)
        @owner, @name = repository.split('/')
        @runner = runner
      end

      def pulls
        pulls = []
        after = nil
        loop do
          page = query(PULLS, after:).dig('repository', 'pullRequests')
          raise Error, 'GitHub returned no pull request list.' unless page

          pulls.concat(page.fetch('nodes').map { with_all_comments(it) })
          return pulls unless page.dig('pageInfo', 'hasNextPage')

          after = page.dig('pageInfo', 'endCursor')
        end
      end

      private

      # A fork is never judged or posted on, so its older comments are never needed. A failed read keeps the
      # comments already read and marks the history incomplete, so one PR cannot cost the others their report.
      def with_all_comments(pull)
        return pull if pull['isCrossRepository']

        connection = pull.fetch('comments')
        while connection.dig('pageInfo', 'hasPreviousPage')
          older = older_comments(pull, connection)
          return pull.merge('comments' => connection, 'commentsIncomplete' => true) unless older

          connection = { 'pageInfo' => older['pageInfo'], 'nodes' => older['nodes'] + connection['nodes'] }
        end
        pull.merge('comments' => connection)
      end

      def older_comments(pull, connection)
        query(COMMENTS, number: pull['number'], before: connection.dig('pageInfo', 'startCursor'))
          .dig('repository', 'pullRequest', 'comments')
      rescue Error, JSON::ParserError
        nil
      end

      def query(text, **variables)
        input = JSON.generate(query: text, variables: { owner: @owner, name: @name, **variables })
        out, err, status = @runner.call(['gh', 'api', 'graphql', '--input', '-'], input)
        raise Error, "GitHub GraphQL failed: #{err.strip}" unless status.success?

        response = JSON.parse(out)
        raise Error, 'GitHub GraphQL returned errors.' if response['errors'] || !response['data'].is_a?(Hash)

        response['data']
      end
    end
  end
end
