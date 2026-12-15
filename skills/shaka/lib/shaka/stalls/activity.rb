# frozen_string_literal: true

require 'time'
require_relative '../publication/agent_post'
require_relative '../walkthrough/history'

module Shaka
  class Stalls
    # Reads when a PR last showed agent activity, from GitHub's timestamps, never the agent's own Last
    # observed activity cell, whose time zone is free text. GitHub does not record which edits and comments
    # are the agent's, so three proxies count: the last description edit, the head commit, and comments in
    # Shaka's own format from accounts with write access. Bots, other tools' markers, and comments from
    # anyone else do not.
    class Activity
      # Agents post under a maintainer's login. The permission lookup decides; with none, the association does.
      ASSOCIATIONS = %w[OWNER MEMBER COLLABORATOR].freeze
      # A whole marker, so a person quoting a broken one is not taken for the agent.
      SHAKA_OPENING = /\A(?:<!-- shaka:[^\n]*?-->|#{AgentPost::IDENTITY})/
      WRITE = %w[write admin].freeze
      # Permission answers that settle a login as not a writer; anything else leaves it unverified.
      NOT_WRITE = %w[none read prefiltered].freeze
      PENDING_RUNS = %w[QUEUED IN_PROGRESS WAITING PENDING REQUESTED].freeze
      PENDING_STATES = %w[PENDING EXPECTED].freeze

      # Logins whose Shaka-format comments could count, as [members, others], so the caller can look each
      # group up once and a failed lookup of outside logins cannot cost members theirs.
      def self.commenters(pulls)
        candidates = pulls.flat_map { Array(it.dig('comments', 'nodes')) }.select { candidate?(it) }
        members = candidates.select { member?(it) }.map { it.dig('author', 'login') }.uniq
        [members, candidates.map { it.dig('author', 'login') }.uniq - members]
      end

      def self.member?(comment) = ASSOCIATIONS.include?(comment['authorAssociation'])

      # A walkthrough may open with a shorter identity line, so the publisher's own walkthrough shape counts too.
      def self.candidate?(comment)
        body = comment['body'].to_s.lstrip
        !comment.dig('author', 'login').to_s.empty? && !bot?(comment['author']) && !body.start_with?(ALERT_MARK) &&
          (body.match?(SHAKA_OPENING) || WalkthroughText.rendered?(body))
      end

      def self.bot?(actor) = actor.is_a?(Hash) && (actor['__typename'] == 'Bot' || AgentPost.bot?(actor['login']))

      # `permissions` maps a login to its repository permission; nil trusts the association alone.
      def initialize(permissions: nil)
        @permissions = permissions
      end

      # The latest activity the scan can prove. A bot that edited the description last hides when the agent
      # last edited it, so the description then counts from creation.
      def since(pull)
        times = [bot_edited?(pull) ? pull['createdAt'] : pull['lastEditedAt'] || pull['createdAt'],
                 head_commit(pull)&.dig('committedDate')]
        times(times + comment_times(pull) { writer?(it) }).max
      end

      # The latest the hidden activity can be: the agent's last description edit came before a bot's, and a
      # comment whose author's permission could not be read may be the agent's. Nil when comments went unread,
      # since nothing then bounds the hidden activity.
      def latest_possible(pull)
        return if unread?(pull)

        times([since(pull).iso8601, *hidden(pull).values]).max
      end

      # What kept the scan from seeing all activity: the source of the latest hidden activity.
      def hidden_reason(pull)
        return 'comment_history_incomplete' if unread?(pull)

        hidden(pull).max_by { |_, time| Time.iso8601(time) }&.first
      end

      # The rollup reports FAILURE while another check still runs, so each check's own state decides. A head
      # with more checks than one page holds counts as pending, since an unread check may still run.
      def pending_checks?(pull)
        rollup = head_commit(pull)&.dig('statusCheckRollup') || {}
        contexts = rollup['contexts'] || {}
        PENDING_STATES.include?(rollup['state']) || contexts.dig('pageInfo', 'hasNextPage') ||
          Array(contexts['nodes']).any? { PENDING_RUNS.include?(it['status']) || PENDING_STATES.include?(it['state']) }
      end

      private

      # Unread conversation pages or review threads may hold the agent's latest comment.
      def unread?(pull) = pull['commentsIncomplete'] || pull['reviewsIncomplete']

      def bot_edited?(pull) = self.class.bot?(pull['editor']) && !pull['lastEditedAt'].nil?

      # Each kind of activity the scan cannot attribute, with its latest time.
      def hidden(pull)
        unverified = comment_times(pull) { unverified?(it) }.max_by { Time.iso8601(it) }
        { 'bot_edited_description' => (pull['lastEditedAt'] if bot_edited?(pull)),
          'permission_unavailable' => unverified }.compact
      end

      # The later of the two: a review edited while pending can carry an edit time before its submission.
      def comment_times(pull, &)
        comments(pull).select { self.class.candidate?(it) }.select(&).map do |comment|
          comment.values_at('lastEditedAt', 'createdAt').compact.max_by { Time.iso8601(it) }
        end
      end

      def writer?(comment)
        return ASSOCIATIONS.include?(comment['authorAssociation']) if @permissions.nil?

        WRITE.include?(permission(comment))
      end

      # Any unread permission leaves activity uncertain, an outside account's too: GitHub can label a writer
      # CONTRIBUTOR, and a withheld alert costs less than a wrong one.
      def unverified?(comment)
        self.class.candidate?(comment) && !@permissions.nil? && !(WRITE + NOT_WRITE).include?(permission(comment))
      end

      def permission(comment) = @permissions[comment.dig('author', 'login')]

      def times(values) = values.compact.map { Time.iso8601(it) }

      def head_commit(pull) = pull.dig('commits', 'nodes', 0, 'commit')

      def comments(pull) = Array(pull.dig('comments', 'nodes'))
    end
  end
end
