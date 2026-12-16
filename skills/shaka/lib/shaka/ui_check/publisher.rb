# frozen_string_literal: true

require 'securerandom'
require_relative '../error'
require_relative '../publication/evidence_history'
require_relative '../publication/text'
require_relative '../publication/comment_attachments'
require_relative 'captures'
require_relative 'history'

module Shaka
  module UiCheck
    # Publishes one UI check for the PR head, carrying earlier captures it leaves out under a
    # collapsed history, then folds this account's earlier checks under it.
    class Publisher
      MARKER = /^<!-- shaka:ui-check-(\h{40})-(\h{8}) -->$/
      PENDING_MARKER = /^<!-- shaka:ui-check-pending-(\h{40})-(\h{8}) -->$/
      LIMIT = CommentAttachments::LIMIT
      UPLOAD_ROOM = 100

      def initialize(github, nonce: SecureRandom.hex(4))
        @github = github
        @nonce = nonce
      end

      def call(head:, content:)
        verify_head(head)
        captures, originals, = Captures.prepare(content)
        earlier = open_checks(PublicationText.list(content['earlier'], 'earlier'))
        media = { captures:, originals:, note: CaptureSections.validated_note(content) }
        targets = originals.any? ? CaptureSections.preview_targets(captures:, originals:) : nil
        preview = targets && { body: body(head, content, media, earlier, targets:), targets: }
        publish_comment(head, body(head, content, media, earlier), media, earlier, preview:)
      end

      # The newest check still open, or nil. It is the comment a reader opens for the PR's captures:
      # earlier checks are folded under it and it carries what they showed.
      def current = open_checks([]).max_by { |comment| CommentHistory.order(comment) }

      private

      def verify_head(head)
        raise Error, 'Expected a full commit SHA.' unless head.is_a?(String) && head.match?(/\A\h{40}\z/)

        pr = @github.snapshot
        raise Error, 'Pull request is not open at the expected head.' unless
          pr['state'] == 'OPEN' && pr['headRefOid'] == head
      end

      def publish_comment(head, body, media, earlier, preview: nil)
        attachments = media[:captures] + media[:originals]
        CaptureSections.check_comment!(body, **media.slice(:captures, :originals))
        check_length(body, attachments)
        html = @github.verify_rendering(preview ? preview[:body] : body)
        CaptureSections.verify_rendering!(html, preview[:targets]) if preview
        @github.post_comment(body, attachments:)
        report(confirm_published(head, body, attachments, media), earlier)
      end

      def confirm_published(head, body, attachments, media)
        pending = media[:originals].any?
        published = confirm_uploads(find_published(head, pending:), body, attachments)
        return published unless pending

        markers = [mark(head, pending: true), mark(head)]
        CaptureReadback.confirm_and_promote!(published, submitted: body, github: @github, media:, markers:)
      end

      def body(head, content, media, earlier, targets: nil)
        sections = Captures.render_sections(targets:, **media)
        retired = PublicationText.list(content['retire'], 'retire')
        "#{PublicationText.publisher_identity(content)}\n\n#{mark(head, pending: media[:originals].any?)}\n" \
          "# Verification for [`#{head[0, 7]}`](#{commit_url(head)})\n\n#{sections}\n" \
          "#{history(earlier, media[:note], retired, head)}"
      end

      def mark(head, pending: false) = "<!-- shaka:ui-check-#{'pending-' if pending}#{head}-#{@nonce} -->"

      def commit_url(sha) = "https://github.com/#{@github.repository}/pull/#{@github.number}/commits/#{sha}"

      # The new check's own note decides what it shows; anything else an open earlier check
      # shows is carried with that check's revision, unless the agent retires it.
      def history(earlier, note, retired, head)
        checks = earlier.map { |c| { revision: header_sha(c), source: c['html_url'], body: check_text(c['body']) } }
        blocks = History.carry(checks, shown: Captures.urls(note), retired:, head:)
        History.render(blocks, head:, commit_url: method(:commit_url))
      end

      def header_sha(comment) = CaptureReadback.first_marker(comment['body'])[MARKER, 1]

      # A marked check's text starts after its marker, past the writer line and any publisher note.
      def check_text(body)
        marker = body.match(MARKER)
        marker ? body[marker.end(0)..].delete_prefix("\n") : body.sub(EvidenceHistory::KEY, '')
      end

      # Each capture becomes a link to its upload, or to its committed file, so leave room for it.
      def check_length(body, captures)
        length = body.length + captures.sum { |capture| capture.length + UPLOAD_ROOM }
        return if length <= LIMIT

        raise Error, "The UI check would be about #{length} characters, over GitHub's limit of #{LIMIT}. Shorten " \
                     'the note, or retire every remaining capture of a carried check so it is no longer carried.'
      end

      # Folded checks already point at a newer one, so only open checks can still hold evidence.
      # Checks posted before this command carry no marker, so the agent names them.
      def open_checks(selected)
        @account = @github.viewer_login
        raise Error, 'Authenticated GitHub login is unavailable.' unless @account.is_a?(String) && !@account.empty?

        comments = unix_comments
        named = selected.map { |id| named_check(comments, id) }
        (comments.select { |comment| marker_check?(comment, MARKER) } | named).reject { |c| folded?(c['body']) }
      end

      # A comment edited on the web can come back with CRLF line endings.
      def unix_comments = @github.issue_comments.each { |c| c['body'] = c['body'].to_s.gsub("\r\n", "\n") }

      def named_check(comments, id)
        comment = comments.find { |row| row['id'] == id }
        raise Error, "Earlier UI check #{id} is pending and unconfirmed." if marker_check?(comment, PENDING_MARKER)
        return comment if own?(comment)

        raise Error, "Earlier UI check #{id} is not this account's AI-authored comment on this PR."
      end

      def own?(comment) = comment&.dig('user', 'login') == @account && comment['body'].to_s.start_with?('🤖 ')
      def folded?(body) = body.sub(EvidenceHistory::KEY, '').start_with?("#{EvidenceHistory::MARKER} ")
      def marker_check?(row, pattern) = own?(row) && CaptureReadback.first_marker(row['body']).match?(pattern)

      def find_published(head, pending: false)
        found = unix_comments.select { |c| own?(c) && CaptureReadback.header_line(c['body']) == mark(head, pending:) }
        raise Error, 'The posted UI check is missing from the comment listing; inspect the PR.' unless found.one?

        found.first
      end

      # gh rewrites a referenced file to its upload and appends the rest, so each capture adds a URL.
      def confirm_uploads(published, submitted, captures)
        added = Captures.urls(published['body']) - Captures.urls(submitted)
        local = captures.map { |capture| capture.split('#', 2).first }
                        .select { |path| Captures.local_reference?(published['body'], path) }
        return published if added.length >= captures.length && local.empty?

        raise Error, "UI check #{published['html_url']} is missing captures; inspect and edit it."
      end

      def report(published, earlier)
        ids = earlier.map { |c| c['id'] }
        base = { 'comment' => published['html_url'], 'id' => published['id'], 'collapsed' => [], 'unavailable' => [] }
        ids.empty? ? base : base.merge(EvidenceHistory.new(@github).collapse(ids, current: published['id']))
      end
    end
  end
end
