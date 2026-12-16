# frozen_string_literal: true

require_relative '../error'

module Shaka
  class FinishCheck
    # Writes the shaka/evidence status on a commit; FinishCheck includes it and supplies `@github`.
    module StatusWriter
      private

      def write(head, result, target_url)
        fields = { state: result['state'], description: result['description'], context: CONTEXT,
                   target_url: }.compact
        post = -> { @github.api("repos/#{@github.repository}/statuses/#{head}", method: 'POST', fields:) }
        # One retry: a lost write would leave the earlier result, perhaps a success, on a head that now fails.
        begin
          post.call
        rescue Error
          post.call
        end
      end
    end
  end
end
