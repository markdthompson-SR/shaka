# frozen_string_literal: true

require_relative '../error'

module Shaka
  class GitHub
    # The account this token publishes as, which decides the comments Shaka treats as its own.
    # A personal token answers GET /user. A GitHub App installation token, such as a Cursor cloud
    # agent's, gets 403 there. Every run of that app posts as the same bot account, so its comments
    # cannot show which run wrote them, and Shaka refuses to publish with it. The refusal names the
    # bot: GET /installation/repositories, which only an installation token can read, confirms the
    # token's kind, and GraphQL `viewer` names the account, such as `github-actions[bot]`.
    class PublisherLogin
      BOT = /\A[\w-]+\[bot\]\z/
      VIEWER = 'query { viewer { login } }'

      def initialize(github) = @github = github

      def call
        login(@github.api('user'))
      rescue Error => e
        raise unless e.http_status == 403 && installation_token?

        raise Error, shared_account_message
      end

      private

      def installation_token?
        @github.api('installation/repositories?per_page=1')
        true
      rescue Error
        false
      end

      def shared_account_message
        "This GitHub App installation token publishes as #{bot_name}, which every run of the app shares, " \
          "so Shaka cannot tell its own comments from another run's. Publish from gh signed in as a " \
          'person (`gh auth login`); shakacode/shaka#971 tracks support for app tokens.'
      end

      def bot_name
        name = @github.graphql(VIEWER).dig('viewer', 'login')
        name.is_a?(String) && name.match?(BOT) ? name : "the app's bot account"
      rescue Error
        "the app's bot account"
      end

      def login(answer)
        value = answer['login'] if answer.is_a?(Hash)
        return value if value.is_a?(String) && !value.empty?

        raise Error, 'GitHub did not return the authenticated account.'
      end
    end
  end
end
