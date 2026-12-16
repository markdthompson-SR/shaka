# frozen_string_literal: true

require 'json'
require_relative '../error'
require_relative '../public_comments/bounded_list'
require_relative '../public_comments/reply_guard'
require_relative 'publication'
require_relative 'feature_guard'
require_relative 'managed_region'
require_relative 'merge_warning_region'
require_relative 'rendered_prose'
require_relative 'deferred_rendering'
require_relative 'comment_attachments'
require_relative '../github/description_publishing'
require_relative '../github/publisher_login'

module Shaka
  # Publishes rendered Markdown, checking GitHub's own rendering before anything is written
  # and confirming the stored body afterwards.
  module Publishing
    include DescriptionPublishing
    include DeferredRendering
    include CommentAttachments

    VERBATIM = 'Quoted text.'
    REPLY_PAGES = 20

    # GitHub stores the literal text backslash-u-0000 as backslash-caret-at (seen on PR #1115),
    # so a body quoting that escape reads back changed. Only that rewrite is applied.
    def self.as_stored(text) = text.gsub('\\u0000', '\\^@')

    # `verbatim` names quoted text the rendering check leaves to the caller; see verify_rendering.
    # `stored_check` opts in to checking the stored comment when GitHub refuses its renderer; it
    # receives the stored rendering and raises to take the write back. See DeferredRendering.
    def reply(body:, key:, comment: nil, trust_config: nil, verbatim: [], # rubocop:disable Metrics/ParameterLists
              machine_path: PublicComments::TrustConfig::MACHINE_PATH, stored_check: nil)
      mark = reply_mark(key)
      content = "#{mark}\n#{publishable(body)}"
      target = positive_integer(comment) if comment
      pull
      existing = prepared_reply(target, mark, trust_config, machine_path)
      html = rendering_before_write(content, verbatim, stored_check)
      written = write_reply(existing, content, target, headers: html ? [] : [FULL])
      return confirmed(written, content) if html

      checked_after_write(existing, written, target, Pending.new(content, stored_check))
    end

    def prepared_reply(target, mark, trust_config, machine_path)
      account = viewer
      listed = replies(target)
      PublicComments::ReplyGuard.new(self, trust_config:, machine_path:).check(listed, target, account)
      listed.find { |reply| ours?(reply, mark, account) && (!target || reply['in_reply_to_id'] == target) }
    end

    # A body GitHub will not render correctly must never reach the pull request. Each `verbatim`
    # text, such as a reviewer report, is published as written, so only the text around it gets
    # the escape and table checks; the caller checks how the whole rendering keeps its structure.
    # Each text stands in for its first occurrence only, so a copy in surrounding text stays checked.
    def verify_rendering(body, verbatim: [])
      html = markdown(body)
      checked = quoted_out(body, verbatim)
      RenderedProse.check!(checked, checked == body ? html : markdown(checked))
      html
    end

    def markdown(text)
      capture(['gh', 'api', 'markdown', '--method', 'POST', '--input', '-'],
              input: JSON.generate({ mode: 'gfm', text: text }))
    rescue Error => e
      raise unless e.http_status == 403

      raise Refused, 'GitHub refused its Markdown renderer (POST /markdown), so the rendering cannot be ' \
                     'checked before writing.'
    end

    private

    def quoted_out(body, verbatim)
      verbatim.reject(&:empty?).reduce(body) { |text, quoted| text.sub(quoted) { VERBATIM } }
    end

    # Only a comment this account wrote, whose body opens with the marker, is ours to replace.
    def ours?(comment, mark, account)
      comment['body'].to_s.start_with?(mark) && comment.dig('user', 'login') == account
    end

    def viewer = @viewer ||= GitHub::PublisherLogin.new(self).call

    # Only the marked region is ours; anything a person or another bot added stays.
    def merge(existing, body)
      existing = Publishing.without_archive_guard(existing)
      managed = "#{OPEN_MARK}\n#{body}#{CLOSE_MARK}"
      return managed if existing.strip.empty?

      opens = existing.scan(OPEN_MARK).size
      closes = existing.scan(CLOSE_MARK).size
      return MergeWarningRegion.prepend(existing, managed) if opens.zero? && closes.zero?

      check_region(existing, opens, closes)
      prefix, rest = existing.split(OPEN_MARK, 2)
      "#{prefix}#{managed}#{rest.split(CLOSE_MARK, 2).last}"
    end

    # Carried usage records grow the body; GitHub would otherwise reject it with an opaque error.
    def check_length(body) = body.length <= 65_536 ? body : raise(Error, "Body exceeds GitHub's 65536-character limit.")

    # This update rewrites the whole body, so an edit that landed while it was prepared
    # would be erased. Re-reading narrows that window; it does not close it, because
    # GitHub offers no compare-and-swap for a pull request body.
    def check_unchanged(existing, original) = FeaturePublication.unchanged!(self, existing, original)

    # Rewriting an ambiguous region would delete whatever sits between the wrong markers.
    def check_region(existing, opens, closes)
      return if opens == 1 && closes == 1 && existing.index(OPEN_MARK) < existing.index(CLOSE_MARK)

      raise Error, 'The description has an ambiguous or malformed managed region; repair it before publishing.'
    end

    def write_reply(existing, content, target, headers: [])
      return existing if existing && existing['body'] == content

      path = if existing
               "repos/#{@repository}/#{comments_collection(target)}/comments/#{positive_integer(existing['id'])}"
             elsif target
               "repos/#{@repository}/pulls/#{@number}/comments/#{target}/replies"
             else
               "repos/#{@repository}/issues/#{@number}/comments"
             end
      api(path, method: existing ? 'PATCH' : 'POST', fields: { body: content }, headers:)
    end

    # gh has no --slurp, and --paginate concatenates pages into invalid JSON,
    # so the shared bounded reader requests one page at a time.
    def replies(target)
      path = "repos/#{@repository}/#{comments_collection(target)}/#{@number}/comments"
      PublicComments::BoundedList.new(self, max_pages: REPLY_PAGES, label: 'Comment listing').call(path)
    end

    def comments_collection(target) = target ? 'pulls' : 'issues'

    def reply_mark(key)
      raise Error, 'Expected a short reply key of letters, digits, hyphens or underscores.' unless
        key.is_a?(String) && key.match?(/\A[\w-]{1,64}\z/)

      "<!-- shaka:reply:#{key} -->"
    end

    def pull = api(pull_path)
    def pull_path = "repos/#{@repository}/pulls/#{@number}"

    def publishable(body)
      body = utf8(body)
      raise Error, 'Publication body must be nonempty.' if body.strip.empty?

      body
    end

    def confirmed(published, expected)
      raise Error, 'GitHub API response must be an object.' unless published.is_a?(Hash)
      return published if [expected, Publishing.as_stored(expected)].include?(published['body'])

      raise Error, 'The stored body does not match what was submitted; inspect the pull request before retrying.'
    end
  end
end
