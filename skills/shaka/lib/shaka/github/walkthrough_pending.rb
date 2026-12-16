# frozen_string_literal: true

require_relative '../error'
require_relative '../publication/deferred_rendering'
require_relative '../publication/rendered_prose'
require_relative '../publication/stored_rendering'

module Shaka
  # When GitHub refuses its Markdown renderer, as Claude Code cloud sessions do, a walkthrough is
  # created as a pending review, which only its author can see. The rendering GitHub stores for its
  # body is checked, and the review is submitted only when every check passes; otherwise it is
  # deleted, so nothing reaches the pull request.
  module WalkthroughPending
    CHECKED_PENDING = 'checked on a pending review before submitting it, because GitHub refused its Markdown renderer'
    # Earlier walkthroughs cannot be collapsed there, so their notes would stay beside every new set.
    NO_NOTES = 'GitHub refused its Markdown renderer, so earlier walkthroughs cannot be collapsed and their notes ' \
               'would stay beside new ones; publish the walkthrough without notes.'

    private

    # The created review and, when its rendering was checked while pending, a note saying so. Yields the
    # rendering of the body and notes, joined, for the prose limits.
    def created_walkthrough(head, body, notes, &)
      rendered = rendered_texts([body, *notes.map { |note| note['body'] }])
      unless rendered
        raise Error, NO_NOTES unless notes.empty?

        return [pending_walkthrough(head, body, &), CHECKED_PENDING]
      end

      yield rendered.join("\n")
      [create_walkthrough(head, body, notes), nil]
    end

    # GitHub's rendering of each text, or nil when the renderer is refused and the stored rendering is checked instead.
    def rendered_texts(texts)
      texts.map { |text| verify_rendering(text) }
    rescue DeferredRendering::Refused
      nil
    end

    # Yields the stored rendering of the body for the prose limits. The head is read again just before
    # submission, so a walkthrough for a commit the PR has moved past is deleted, not published.
    def pending_walkthrough(head, body)
      id = pending_id(create_walkthrough(head, body, [], submit: false))
      submitting = false
      begin
        yield stored_body(id, head, body)
        same_base!(verify_head(head, rest: true))
        submitting = true
        submit_pending(id)
      rescue StandardError, Interrupt => e # any failure before submission starts, even an interrupt, deletes it
        submitting ? raise : discard_pending(id, e)
      end
    end

    # The gates the walkthrough cites came from the base read first, so a retarget meanwhile deletes it.
    def same_base!(pull)
      return if pull['baseRefName'] == @walkthrough_base

      raise Error, "The pull request's base changed to #{pull['baseRefName']} while the walkthrough was pending."
    end

    def pending_id(pending)
      id = pending['id'] if pending.is_a?(Hash)
      return id if id.is_a?(Integer) && id.positive?

      raise Error, 'GitHub created a pending walkthrough review without a usable ID; delete it on the pull request.'
    end

    # A lost answer may hide a submission that landed, so the review is left for the person to inspect.
    # Its head check is already spent, so a review still pending is deleted rather than submitted by hand.
    def submit_pending(id)
      api("#{reviews_path}/#{id}/events", method: 'POST', fields: { event: 'COMMENT' })
    rescue Error => e
      raise Error, "#{e.message} Review #{id} passed its checks but may still be pending; if it is, delete it on " \
                   'the pull request and publish the walkthrough again.'
    end

    def stored_body(id, head, body)
      review = api("#{reviews_path}/#{id}", headers: [DeferredRendering::FULL])
      unless review.values_at('state', 'commit_id', 'body') == ['PENDING', head, body]
        raise Error, 'The pending walkthrough review did not keep its commit or body.'
      end

      html = review['body_html']
      raise Error, 'GitHub returned no stored rendering to check.' unless html.is_a?(String) && !html.strip.empty?

      normalized = StoredRendering.normalize(html, body)
      RenderedProse.tables!(body, normalized)
      stored_escapes!(normalized)
      normalized
    end

    def discard_pending(id, error)
      reason = error.is_a?(Interrupt) ? 'Interrupted.' : error.message
      begin
        api("#{reviews_path}/#{id}", method: 'DELETE')
      rescue Error => e
        raise Error, "#{reason} Deleting pending review #{id} failed (#{e.message}); only you can see it, " \
                     'and GitHub allows one pending review per person, so delete it on the pull request.'
      end
      raise Error, "#{reason} The pending review was deleted; nothing was published."
    end
  end
end
