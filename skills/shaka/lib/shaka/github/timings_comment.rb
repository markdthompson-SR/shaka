# frozen_string_literal: true

require 'time'
require_relative '../error'
require_relative '../public_comments/bounded_list'
require_relative '../publication/agent_time'
require_relative '../publication/links'
require_relative '../publication/merge_warning_region'
require_relative '../publication/text'
require_relative '../publication/timings_details'

module Shaka
  # Keeps one timings comment on a pull request, which the description links. The comment is posted once
  # and edited in place afterwards, so its link never changes and an update notifies no one.
  module TimingsComment
    TIMINGS_MARK = '<!-- shaka:timings -->'
    TIMINGS_PAGES = 20
    RENDERED = /^<!-- shaka:timings-rendered (\S+) -->$/
    LIMIT = 65_536 # GitHub's limit on a comment body, in characters.

    # Wait times are the optional part, so a comment that would pass GitHub's limit is rendered once more without
    # them; every total stays. The block gives the length GitHub would receive for a text.
    def self.fitted(timeline, time_zone)
      full = TimingsDetails.comment(timeline, time_zone)
      return full if full.nil? || yield(full) <= LIMIT

      sessions = Array(timeline['agent_time']).map { |entry| entry.except(*AgentTime::INTERVALS) }
      TimingsDetails.comment(timeline.merge('agent_time' => sessions), time_zone)
    end

    def self.body(identity, text, rendered_at)
      "#{TIMINGS_MARK}\n#{identity}\n\n#{text.strip}\n\n<!-- shaka:timings-rendered #{rendered_at.utc.iso8601(3)} -->\n"
    end

    # One description update's timings comment, with one description write per update. When this account already
    # has a timings comment, the comment is edited with the new timings first and the description then links it;
    # when the edit fails, the description keeps every timing instead. On a pull request's first update the
    # description keeps every timing and the comment is posted once that description is published and its labels
    # follow it, so a refused update posts nothing and the next update links the comment. Nothing is ever deleted:
    # sessions posting at once all link the oldest from then on. Wait times are the one exception: only the
    # comment keeps when each wait on a person started and ended, so a description that keeps every timing has
    # their totals alone.
    class Run
      NEWER = 'The timings comment already holds later timings, so this update keeps every timing in the description.'
      CHANGED = 'The timings comment changed while this update was preparing, so it is left alone.'
      UNMARKED = 'The timings comment no longer carries its marker, so it is left alone.'

      # A rendering preview checks a head's renderers inside the installed helper, so it writes no comment.
      def initialize(warn: Kernel.method(:warn), preview: false)
        @warn = warn
        @preview = preview
      end

      # Lists this account's timings comment before the timeline is built, so the timings it carries and the comment
      # this update edits come from one read; a rendering preview reads it too, though it writes no comment. After a
      # failed listing the update edits no comment, so it never replaces the comment's timings with a smaller set.
      def lookup(github)
        @listed = [github.timings_comment, nil]
        @listed.first
      rescue StandardError => e
        @listed = [nil, e]
        nil
      end

      # The text GitHub holds for the comment this update's description links, or nil when it links none.
      def linked_text = (@linked_text if @filled&.fetch('linked', false))

      # The timeline to render with the comment's URL once the comment holds current timings, or nil to render inline.
      def prepare(github, content, timeline, pull, time_zone)
        @filled = @found = @comment = @linked_text = nil
        @github = github
        @identity = PublicationText.identity(content['identity'])
        @began ||= Time.now.utc
        linked = timeline.merge('rendered_at' => Time.now.utc)
        @text = text(linked, pull, time_zone)
        @comment = find(github, pull) if @text
        link(linked) if @comment
      # Any failure, such as a comment listing in an unexpected shape, keeps every timing in the description.
      rescue StandardError => e
        unprepared(e)
      end

      # The comment is stamped with when the update began, before it read anything, so a comment from an update that
      # began later counts as newer even when this one renders after it. The timings themselves count to the render.
      def publish(github, **, &)
        @began = Time.now.utc
        published = github.description(**, &)
        @filled ? published.merge('timings_comment' => @filled) : published
      end

      # Runs the label sync, then posts the timings comment when this account has none yet. Posting only after the
      # labels follow this update's description keeps the post from delaying them.
      def after_labels(published)
        result = yield
        posted = (post if @text && !@found)
        published['timings_comment'] = posted.merge('posted' => true, 'linked' => false) if posted
        result
      end

      private

      def link(timeline)
        @filled = fill.merge('linked' => true)
        timeline.merge(TimingsDetails::LINK => @comment['html_url'])
      end

      def unprepared(error)
        @warn.call("shaka: timings stay in the description; the timings comment could not be updated: #{error.message}")
        @filled = { 'linked' => false, 'error' => error.message } if @comment
        @comment = @text = nil
      end

      # Runs the description write's own structure checks first, so a body that write will refuse leaves the comment
      # alone and posts nothing.
      def writable_description?(pull)
        @github.check_description_structure(pull)
        true
      rescue Error
        @text = nil
        false
      end

      # An owned comment counts as found even when it cannot be linked, so the update never posts another.
      def find(github, pull)
        return unless writable_description?(pull)

        found, error = @listed || [github.timings_comment]
        raise error if error

        @found = !found.nil?
        usable(found)
      end

      # GitHub serves a conversation comment under /pull/ and /issues/; the description links the /pull/ form.
      def usable(comment)
        url = comment&.fetch('html_url', nil).to_s.sub(%r{/issues/(\d+)#issuecomment-}, '/pull/\1#issuecomment-')
        comment.merge('html_url' => url) if url.match?(PublicationLinks::REVIEW_URL)
      end

      # An older renderer, as a rendering preview of an older head loads, makes no timings comment.
      def text(timeline, pull, time_zone)
        return if @preview || !TimingsDetails.public_method_defined?(:summary)

        TimingsComment.fitted(AgentTime.attach(timeline, pull), time_zone) { |text| measured(text) }
      end

      def measured(text) = TimingsComment.body(@identity, text, @began || Time.now.utc).length

      def post
        usable(@github.post_timings_comment(body))
      # The description is already published, so any failure here only warns.
      rescue StandardError => e
        @warn.call("shaka: the timings comment could not be posted; the next update tries again: #{e.message}")
        nil
      end

      # Reads the comment right before editing it. A comment whose marker was removed, that changed since this update
      # listed it, or that already holds a later update's timings is left alone, and the description keeps every
      # timing, so the next update merges this one's with the comment's.
      def fill
        @github.verify_timings_rendering(body)
        stored = @github.timings_comment_body(@comment['id'])
        raise Error, UNMARKED unless stored.start_with?(TIMINGS_MARK)
        raise Error, CHANGED unless stored == @comment['body']

        raise Error, NEWER if later?(stored)

        updated = @github.update_timings_comment(@comment['id'], body).merge('updated' => true)
        @linked_text = body
        updated
      end

      def body = TimingsComment.body(@identity, @text, @began)

      # Timings rendered after this update began are newer, unless their time is still in the future: a machine
      # whose clock runs ahead must not keep later updates from replacing them.
      def later?(stored)
        time = Time.iso8601(stored[RENDERED, 1].to_s)
        time > @began && time <= Time.now.utc
      rescue ArgumentError
        false
      end
    end

    # This account's oldest timings comment as listed, with its body, or nil when it has none.
    def timings_comment = own_timings_comments.min_by { it['id'] }&.slice('id', 'html_url', 'body')

    # Posts a timings comment. Like the description, it passes GitHub's rendering check before it is written.
    # Sessions posting at once each post one; later updates link this account's oldest.
    def post_timings_comment(body)
      verify_rendering(body)
      posted = confirmed(api("repos/#{@repository}/issues/#{@number}/comments", method: 'POST', fields: { body: }),
                         body)
      raise Error, 'Posted timings comment has no identifier.' unless posted['id'].is_a?(Integer)

      posted.slice('id', 'html_url')
    end

    # Edits check rendering before their last read of the comment, so that read stays right before the edit.
    def verify_timings_rendering(body) = verify_rendering(body)

    # The description write's structure checks: its merge-warning region and its managed region.
    def check_description_structure(pull)
      merge(MergeWarningRegion.answered_by_merge(pull['body'].to_s, @repository, pull), '')
    end

    def timings_comment_body(id) = api("repos/#{@repository}/issues/comments/#{positive_integer(id)}")['body'].to_s

    def update_timings_comment(id, body)
      path = "repos/#{@repository}/issues/comments/#{positive_integer(id)}"
      confirmed(api(path, method: 'PATCH', fields: { body: publishable(body) }), body).slice('id', 'html_url')
    end

    private

    def own_timings_comments
      account = viewer
      PublicComments::BoundedList.new(self, max_pages: TIMINGS_PAGES, label: 'Comment listing')
                                 .call("repos/#{@repository}/issues/#{@number}/comments")
                                 .select { it['id'].is_a?(Integer) && ours?(it, TIMINGS_MARK, account) }
    end
  end
end
