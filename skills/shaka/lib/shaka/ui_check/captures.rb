# frozen_string_literal: true

require_relative '../error'
require_relative '../publication/comment_attachments'
require_relative '../publication/text'
require_relative 'capture_sections'

module Shaka
  module UiCheck
    # Resolves attachment paths and Markdown destinations against OS file identity.
    module CapturePaths
      DESTINATION = /\]\((?:<([^<>\r\n]+)>|((?:[^\s()]|\([^\s()]*\))+))(?:\s+[^)\r\n]*)?\)/

      module_function

      def destination(path)
        raise Error, "UI check attachment path must not contain <, >, or line breaks: #{path}" if
          path.match?(/[<>]|\r|\n/)

        path.match?(/[\s()]/) ? "<#{path}>" : path
      end

      def local_reference?(text, path) = text.include?("](#{path})") || text.include?("](<#{path}>)")

      def file_identity(path)
        stat = File.stat(path)
        [stat.dev, stat.ino]
      end

      def matched_resolved(targets, text)
        text.scan(DESTINATION).filter_map { |angled, bare| resolve_target(angled || bare, targets) }.uniq
      end

      def decode_percent(dest)
        utf8 = dest.b.gsub(/%(\h{2})/n) { Regexp.last_match(1).hex.chr(Encoding::ASCII_8BIT) }
                   .force_encoding(Encoding::UTF_8)
        utf8.valid_encoding? ? utf8 : nil
      end

      def resolve_target(dest, targets)
        return nil if dest.match?(%r{\A(?:https?://|#)}i)

        [dest, decode_percent(dest)].compact.uniq.each do |candidate|
          found = target_for(candidate, targets)
          return found if found
        end
        nil
      end

      def target_for(candidate, targets)
        return nil if candidate.include?("\0") || !File.file?(candidate)

        targets[file_identity(candidate)]
      rescue SystemCallError, ArgumentError, EncodingError
        nil
      end
    end

    # The captures a UI check shows, read from its Markdown: uploads, or files a check committed to the
    # repository because its token could not upload (see CommentAttachments).
    module Captures
      URL = %r{https://github\.com/(?:(?:user-attachments/assets|[\w.-]+/[\w.-]+/assets/\d+)/[\w-]+|
                [\w.-]+/[\w.-]+/blob/\h{40}/ui-check/[\w.-]+\?raw=true(?![\w%&=/-]))}x

      module_function

      def urls(body) = body.to_s.scan(URL).uniq

      # Each "PATH#ALT TEXT" names a local file for gh to upload.
      def paths(captures)
        captures.map do |capture|
          path, = split(capture)
          readable = File.file?(path) && File.readable?(path)
          raise Error, "UI check capture is not a readable file: #{path}" unless readable

          path
        end
      end

      def split(capture)
        raise Error, 'Each UI check capture must be a "PATH#ALT TEXT" string.' unless capture.is_a?(String)

        path, alt = capture.split('#', 2)
        [path, alt.to_s.empty? ? File.basename(path) : alt]
      end

      def image?(capture) = split(capture).first.match?(CommentAttachments::IMAGE)
      def local_reference?(text, path) = CapturePaths.local_reference?(text, path)

      def markdown(capture)
        path, alt = split(capture)
        "![#{escaped(alt)}](#{CapturePaths.destination(path)})"
      end

      def escaped(label)
        label.gsub(/[\[\]\\]/) { |char| "\\#{char}" }.gsub('<', '&lt;').gsub(/\s*[\r\n]+\s*/, ' ')
      end

      # Validates captures and originals, returning [captures, originals, attachments].
      def prepare(content)
        captures = PublicationText.list(content['captures'], 'captures')
        originals = PublicationText.list(content['originals'], 'originals')
        attachments = captures + originals
        paths(attachments)
        check_originals(originals, captures:)
        [captures, originals, attachments]
      end

      # Originals belong in the collapsed disclosure; recordings stay in captures and file identities stay unique.
      def check_originals(originals, captures:)
        return if originals.empty?
        unless captures.any? { |entry| image?(entry) }
          raise Error, 'UI check originals require at least one lead image in captures.'
        end

        check_overlap(unique_identities(originals, 'originals', images_only: true),
                      unique_identities(captures, 'captures'))
        check_disjoint_references(captures + originals)
      end

      def check_overlap(orig_keys, cap_keys)
        overlap = orig_keys.keys & cap_keys.keys
        return if overlap.empty?

        paths = overlap.map { |key| orig_keys.fetch(key) }
        raise Error, "UI check lists the same file in captures and originals: #{paths.join(', ')}"
      end

      def unique_identities(entries, field, images_only: false)
        entries.each_with_object({}) do |entry, seen|
          path = images_only ? check_original_image(entry) : split(entry).first
          key = CapturePaths.file_identity(path)
          raise Error, "UI check #{field} must not list the same file twice." if seen.key?(key)

          seen[key] = path
        end
      end

      def check_disjoint_references(entries)
        paths = entries.map { |entry| split(entry).first }
        alts = entries.map { |entry| escaped(split(entry).last) }
        return unless paths.any? { |inner| embeds_reference?(inner, paths, alts) }

        raise Error, 'UI check attachment paths and alt text must not embed another attachment reference ' \
                     'when originals are used.'
      end

      def embeds_reference?(inner, paths, alts)
        refs = ["](#{inner})", "](<#{inner}>)"]
        paths.any? { |outer| outer != inner && refs.any? { |ref| outer.include?(ref) } } ||
          alts.any? { |alt| refs.any? { |ref| alt.include?(ref) } }
      end

      def check_original_image(entry)
        path, = split(entry)
        return path if path.match?(CommentAttachments::IMAGE)

        raise Error, "UI check originals must be image files; leave recordings in captures: #{path}"
      end

      def check_unplaced(attachments, text)
        targets = attachments.to_h { |entry| [CapturePaths.file_identity(path = split(entry).first), path] }
        literal = attachments.map { |entry| split(entry).first }.select { |path| local_reference?(text, path) }
        placed = literal | CapturePaths.matched_resolved(targets, text)
        return if placed.empty?

        raise Error, 'When originals are supplied, leave captures and originals out of body, publisher note, and ' \
                     "history so ui-check can place lead images above collapsed originals: #{placed.join(', ')}"
      end

      def render_sections(**) = CaptureSections.render(**)
    end
  end
end
