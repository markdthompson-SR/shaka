# frozen_string_literal: true

require 'time'
require_relative 'assessment'

module Shaka
  # One history line: in full, shortened, and when its change was recorded, which orders who gives up space first.
  LocalReviewHistoryEntry = Struct.new(:full, :short, :time)

  # A history heading and its lines. `levels` maps an entry to 1 when shortened and 2 when counted only.
  LocalReviewHistorySection = Struct.new(:heading, :noun, :items) do
    def render(levels = {})
      kept = items.filter_map { |entry| [entry.full, entry.short][levels.fetch(entry, 0)] }
      omitted = items.size - kept.size
      count = "- #{omitted} earlier #{noun} stay in the private ledger; this comment has no room for them."
      [heading, [*(count unless omitted.zero?), *kept].join("\n")]
    end

    def size(levels) = render(levels).sum(&:size)
  end

  # Unknown older metadata stays in the private ledger, never promoted to a public comment.
  module LocalReviewPublicTriage
    FIELDS = %w[id summary class disposition commit note reported_as decision by recorded_at].freeze
    CHANGEABLE = FIELDS - %w[id recorded_at]

    module_function

    def snapshots(value) = value.map { |snapshot| snapshot.map { |finding| project(finding) } }

    # Pairs each earlier record with the next record of its finding (nil when the next triage omitted
    # it), the fields that differ, and when that next triage was recorded. A record that only gained a
    # new time adds nothing for a reader, unless it is the only sign that some of its fields stay private.
    def changes(earlier, current)
      states = snapshots(earlier) + snapshots([current])
      states.each_cons(2).flat_map { |before, after| before.filter_map { |old| change(old, after) } }
    end

    def change(old, after)
      # Validation reads IDs as text, so 1 and "1" name one finding.
      new = after.find { |finding| finding['id'].to_s == old['id'].to_s }
      return [old, nil, [], latest(after)] unless new

      fields = CHANGEABLE.reject { |key| old[key] == new[key] }
      [old, new, fields, new['recorded_at']] unless fields.empty? && !old['unpublished_metadata']
    end

    # A finding the next triage omitted left it when that triage was recorded.
    def latest(snapshot) = snapshot.filter_map { |finding| finding['recorded_at'] }.max_by { |time| moment(time) }

    # Ledger times may carry an offset or omit the time of day, so they compare as instants, not text.
    def moment(value)
      text = value.to_s
      Time.iso8601(text.match?(/\A\d{4}-\d{2}-\d{2}\z/) ? "#{text}T00:00:00Z" : text).to_r
    rescue ArgumentError
      -Float::INFINITY
    end

    # A Markdown code span shows its text as written: no links, emphasis or HTML, and no entity growth.
    # Line breaks from older records become spaces. Text a span cannot hold exactly, with a run of
    # backticks, or a space or backtick at either end, takes the encoded form instead, which is longer but exact.
    def code(value)
      text = text(value).gsub(/\s*[\r\n]\s*/, ' ')
      return literal(text) if text.empty? || text.match?(/``|\A[\s`]|[\s`]\z/)

      fence = text.include?('`') ? '``' : '`'
      "#{fence}#{text}#{fence}"
    end

    # The main comment shows every history line whole while it fits GitHub's limit. Past the limit,
    # lines give up space earliest change first: each shortens, then the earliest are counted instead.
    def fit(sections, excess)
      levels = {}.compare_by_identity
      whole = size(sections, levels)
      steps(sections).each do |entry, level|
        break if whole - size(sections, levels) >= excess

        levels[entry] = level
      end
      levels
    end

    def size(sections, levels) = sections.sum { |section| section.size(levels) }

    # Every line that has a shorter form shortens, earliest change first, before the earliest are counted
    # instead. A line without a readable time counts as earliest.
    def steps(sections)
      entries = sections.flat_map(&:items).each_with_index.sort_by { |entry, index| [moment(entry.time), index] }
                        .map(&:first)
      entries.select { |entry| entry.short.size < entry.full.size }.map { |entry| [entry, 1] } +
        entries.map { |entry| [entry, 2] }
    end

    # Encode punctuation before GFM can treat it as links, images, or emphasis inside inline HTML.
    def literal(value)
      text = value.to_s.gsub(/[^\p{Alnum} ]/) { |character| "&##{character.ord};" }
      "<code>#{text}</code>"
    end

    # Reads one recorded value as plain text: an actor as its name and role, a list or object inline.
    def text(value)
      case value
      when nil then 'none'
      when Array then value.map { |item| text(item) }.join(', ')
      when Hash
        return "#{value['name']} (#{value['role']})" if value.keys.sort == %w[name role]

        value.map { |key, item| "#{key} #{text(item)}" }.join(', ')
      else value.to_s
      end
    end

    def project(value)
      kept = value.slice(*FIELDS)
      normalize_actor(kept)
      kept.delete('recorded_at') if kept.key?('recorded_at') && !recording_time?(kept['recorded_at'])
      kept['unpublished_metadata'] = true unless kept == value
      kept
    end

    def normalize_actor(kept)
      return unless kept.key?('by')

      by = actor(kept['by'])
      by ? kept['by'] = by : kept.delete('by')
    end

    def actor(value)
      return unless value.is_a?(Hash)

      LocalReviewAssessment.actor!(value.slice('name', 'role'))
    rescue Shaka::Error
      nil
    end

    def recording_time?(value)
      value.is_a?(String) && value.match?(LocalReviewAssessmentReferences::DATE)
    end
  end
end
