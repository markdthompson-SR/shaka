# frozen_string_literal: true

require 'securerandom'
require_relative '../error'
require_relative '../publication/publishing'
require_relative '../publication/rendered_prose'
require_relative '../publication/text'
require_relative 'history'

module Shaka
  module UiCheck
    # Formats lead images above automatically collapsed original captures in a UI check comment.
    module CaptureSections
      DETAILS_BLOCK = %r{<details\b[^>]*>(?:(?!</?details\b).)*</details>}im
      DISCLOSURE = %r{<details\b[^>]*>\s*<summary>.*?</summary>(.*?)</details>}im
      SUMMARY = 'Original captures'

      module_function

      def validated_note(content)
        note = PublicationText.required(content['body'], 'body').strip
        return note unless History.reserved?(note)

        raise Error, 'UI check body must not contain Shaka history markers; earlier evidence is carried for you.'
      end

      # In originals mode, ui-check owns attachment layout: lead images sit above collapsed originals.
      # Optional `targets` substitutes space-free sentinel destinations for GitHub Markdown preview.
      def render(note:, captures:, originals:, targets: nil)
        return note if originals.empty?

        Captures.check_unplaced(captures + originals, note)
        "#{note}\n\n#{generated_block(captures:, originals:, targets:)}"
      end

      def check_comment!(comment, captures:, originals:)
        return if originals.empty?

        block = generated_block(captures:, originals:)
        index = comment.rindex(block)
        outside = index ? "#{comment[0, index]}#{comment[(index + block.length)..]}" : comment
        Captures.check_unplaced(captures + originals, outside)
      end

      def generated_block(captures:, originals:, targets: nil)
        leads = format_entries(lead_images(captures), targets&.fetch(:leads))
        origs = format_entries(originals, targets&.fetch(:originals))
        [*leads, originals_section(origs)].join("\n\n")
      end

      def preview_targets(captures:, originals:, token: SecureRandom.hex(8))
        { leads: lead_images(captures).each_index.map { |idx| "shaka-preview-#{token}-lead-#{idx}.png" },
          originals: originals.each_index.map { |idx| "shaka-preview-#{token}-orig-#{idx}.png" } }
      end

      def verify_rendering!(html, targets)
        bare = RenderedProse.bare(html)
        outside = strip_details(bare)
        leads_ok = targets[:leads].all? { |url| rendered_img?(outside, url) }
        origs_ok = preview_disclosure?(bare, targets[:originals])
        return if leads_ok && origs_ok

        raise Error, 'GitHub did not render the originals disclosure and images; check for unclosed code fences ' \
                     'or HTML tags in body (or Markdown renderer changes).'
      end

      def format_entries(entries, targets)
        entries.each_with_index.map do |entry, i|
          targets ? "![#{Captures.escaped(Captures.split(entry).last)}](#{targets.fetch(i)})" : Captures.markdown(entry)
        end
      end

      def rendered_img?(html, url) = html.match?(/<img\b[^>]*\bsrc="#{Regexp.escape(url)}"/i)

      def preview_disclosure?(bare, orig_urls)
        bare.scan(DISCLOSURE) do |inner,|
          match = Regexp.last_match
          next unless top_level?(bare, match.begin(0)) && !inner.match?(/<details\b/i)
          return true if orig_urls.all? { |url| rendered_img?(inner, url) }
        end
        false
      end

      def top_level?(bare, offset)
        bare[0, offset].scan(/<details\b/i).size == bare[0, offset].scan(%r{</details>}i).size
      end

      def strip_details(html)
        out = html.dup
        out while out.gsub!(DETAILS_BLOCK, '')
        out
      end

      def lead_images(captures) = captures.select { |entry| Captures.image?(entry) }
      def originals_section(images) = "<details>\n<summary>#{SUMMARY}</summary>\n\n#{images.join("\n\n")}\n\n</details>"
    end

    # Handles pending-to-active promotion PATCH, readback recovery, and rollback verification.
    module CapturePromotion
      module_function

      def promote!(github, published, updated, markers)
        promoted = patch_with_recovery!(github, published, updated, markers)
        return promoted if CaptureReadback.promoted_body?(promoted, updated, markers.last)

        fail_promotion!(github, published, promoted, markers)
      end

      def patch_with_recovery!(github, published, updated, markers)
        patch_comment(github, published['id'], updated)
      rescue Error => e
        raise Error, recover_after_patch_error(github, published, updated, markers, e)
      end

      def recover_after_patch_error(github, published, updated, markers, error)
        stored = fetch_comment(github, published['id'])
        return "#{error.message}; comment state could not be read back and may still be active." unless stored
        return error.message if CaptureReadback.first_marker(stored['body']) == markers.first
        return "#{error.message} (reverted to pending)." if
          CaptureReadback.normalized(stored['body']) == CaptureReadback.normalized(updated) &&
          revert_promotion(github, published, stored, markers)

        "#{error.message}; rollback to pending was not confirmed, so #{published['html_url']} may still be active."
      end

      def fail_promotion!(github, published, promoted, markers)
        detail = rollback_detail(github, published, promoted, markers)
        raise Error, "UI check #{published['html_url']} did not confirm promotion to active#{detail}; inspect the PR."
      end

      def rollback_detail(github, published, promoted, markers)
        return '' unless active_response?(promoted, markers.last)

        stored = fetch_comment(github, published['id'])
        return ' (reverted to pending)' if stored && CaptureReadback.first_marker(stored['body']) == markers.first
        return ' (reverted to pending)' if
          stored && unchanged_from?(stored, promoted) && revert_promotion(github, published, stored, markers)

        ' and rollback to pending was not confirmed; comment may still be active'
      end

      def unchanged_from?(stored, expected)
        CaptureReadback.normalized(stored['body']) == CaptureReadback.normalized(expected['body'])
      end

      def patch_comment(github, id, body)
        github.api("repos/#{github.repository}/issues/comments/#{id}", method: 'PATCH', fields: { body: })
      end

      def fetch_comment(github, id)
        row = github.api("repos/#{github.repository}/issues/comments/#{id}", method: 'GET')
        row.is_a?(Hash) ? row : nil
      rescue Error
        nil
      end

      def active_response?(row, active_marker)
        row.is_a?(Hash) && CaptureReadback.first_marker(row['body']) == active_marker
      end

      def revert_promotion(github, published, promoted, markers)
        return false unless active_response?(promoted, markers.last)

        restored = patch_comment(github, published['id'], published['body'])
        restored.is_a?(Hash) && CaptureReadback.first_marker(restored['body']) == markers.first
      rescue Error
        false
      end
    end

    # Confirms uploaded lead and original URLs stayed in their intended sections before promotion.
    module CaptureReadback
      HEADER_PREFIX = /\A🤖 [^\n]+\n(?:[ \t]*\n)*(?:_[^\n]+_[ \t]*\n(?:[ \t]*\n)*)?/
      ANY_MARKER = /\A<!-- shaka:ui-check-(?:pending-)?\h{40}-\h{8} -->\z/
      OPEN_FENCE = /\A {0,3}(?:(`{3,})[^`]*|(~{3,}).*)\z/

      module_function

      def header_line(body) = body.to_s.gsub("\r\n", "\n").sub(HEADER_PREFIX, '').lines.first.to_s.chomp

      # Historical lookup tolerates web edits to header formatting while stopping at the first
      # unfenced active or pending marker so a pending comment's body can never spoof an active one.
      def first_marker(body)
        fence = nil
        body.to_s.gsub("\r\n", "\n").each_line do |raw|
          line = raw.chomp
          fence = next_fence(line, fence)
          return line if fence.nil? && line.match?(ANY_MARKER)
        end
        ''
      end

      def next_fence(line, fence)
        return line.match?(/\A {0,3}#{fence[0]}{#{fence.length},}[ \t]*\z/) ? nil : fence if fence

        match = OPEN_FENCE.match(line)
        match && (match[1] || match[2])
      end

      def confirm_and_promote!(published, submitted:, github:, media:, markers:)
        confirm!(published['body'], submitted:, **media.slice(:captures, :originals))
        updated = published['body'].sub(/\A(#{HEADER_PREFIX})#{Regexp.escape(markers.first)}/, "\\1#{markers.last}")
        CapturePromotion.promote!(github, published, updated, markers)
      end

      def promoted_body?(response, expected, marker)
        return false unless response.is_a?(Hash)

        body = response['body'].to_s.gsub("\r\n", "\n")
        header_line(body) == marker && normalized(body) == normalized(expected)
      end

      def confirm!(published_body, submitted:, captures:, originals:)
        return if originals.empty? || confirmed?(published_body, submitted:, captures:, originals:)

        raise Error, 'Uploaded UI check misplaced lead or original captures outside the originals disclosure; ' \
                     'inspect and edit the comment.'
      end

      def confirmed?(published_body, submitted:, captures:, originals:)
        prefix, suffix = generated_parts(submitted, captures:, originals:)
        published = normalized(published_body)
        return false unless prefix && published.start_with?(prefix)

        match = uploaded_block_pattern(captures:, originals:).match(published[prefix.length..])
        return false unless match && suffix_intact?(published[(prefix.length + match.end(0))..], suffix)

        valid_uploads?(match.captures, published_body, submitted:, captures:)
      end

      def suffix_intact?(rest, suffix)
        tail = suffix.chomp
        rest.start_with?(tail) && (rest.length == tail.length || rest[tail.length] == "\n")
      end

      def normalized(body) = Publishing.as_stored(body.to_s.gsub("\r\n", "\n"))

      def generated_parts(submitted, captures:, originals:)
        norm = normalized(submitted)
        block = normalized(CaptureSections.generated_block(captures:, originals:))
        index = norm.rindex(block)
        index ? [norm[0, index], norm[(index + block.length)..]] : nil
      end

      def uploaded_block_pattern(captures:, originals:)
        leads = CaptureSections.lead_images(captures).map { |entry| image_pattern(entry) }.join("\n\n")
        origs = originals.map { |entry| image_pattern(entry) }.join("\n\n")
        summary = Regexp.escape(CaptureSections::SUMMARY)
        %r{\A#{leads}\n\n<details>\n<summary>#{summary}</summary>\n\n#{origs}\n\n</details>}
      end

      def image_pattern(entry)
        alt = Publishing.as_stored(Captures.escaped(Captures.split(entry).last))
        "!\\[#{Regexp.escape(alt)}\\]\\((#{Captures::URL})\\)"
      end

      def valid_uploads?(urls, published_body, submitted:, captures:)
        before = url_counts(submitted)
        after = url_counts(published_body)
        fresh_urls?(urls, before, after) &&
          added_url_count(before, after) - urls.length <= captures.count { |entry| !Captures.image?(entry) }
      end

      def fresh_urls?(urls, before, after) = urls.uniq == urls && urls.all? { |u| before[u].zero? && after[u] == 1 }
      def added_url_count(before, after) = after.sum { |url, count| [count - before[url], 0].max }
      def url_counts(body) = body.to_s.scan(Captures::URL).tally.tap { |counts| counts.default = 0 }
    end
  end
end
