# frozen_string_literal: true

require_relative '../error'
require_relative '../publication/text'
require_relative 'composer_parts'

module Shaka
  module UiCheck
    # Packs auto-placed callouts inside 0..shot_height and rejects vertical overlap.
    module ComposerCalloutLayout
      MIN_GAP = 8

      module_function

      def resolve(callouts, shot_height:)
        check_mode!(callouts)
        ordered = callouts.sort_by { |callout| [callout.y, callout.index] }
        spaced = callouts.first.auto_y ? pack_up(pack_down(ordered), shot_height) : ordered
        verify!(spaced, shot_height)
        spaced.sort_by(&:index)
      end

      def check_mode!(callouts)
        return if callouts.all?(&:auto_y) || callouts.none?(&:auto_y)

        raise Error, 'Comparison callouts must either set y on every callout or omit y on all callouts ' \
                     'for automatic spacing.'
      end

      def pack_down(ordered)
        ordered.each_with_object([]) do |callout, out|
          if out.any?
            min_y = out.last.bottom_y + MIN_GAP + callout.top_extent
            callout = callout.with(y: min_y.to_f) if callout.y < min_y
          end
          out << callout
        end
      end

      def pack_up(ordered, shot_height)
        ordered.reverse.each_with_object([]) do |callout, out|
          limit = out.empty? ? shot_height : out.last.top_y - MIN_GAP
          max_y = limit - callout.bottom_extent
          out << (callout.y > max_y ? callout.with(y: max_y.to_f) : callout)
        end.reverse
      end

      def verify!(ordered, shot_height)
        ordered.each do |callout|
          next unless callout.top_y.negative? || callout.bottom_y > shot_height

          raise Error, "Comparison callouts do not fit vertically in shot_height #{shot_height}; " \
                       'increase shot_height or set explicit y values.'
        end
        ordered.each_cons(2) do |prev, curr|
          next unless prev.bottom_y > curr.top_y

          raise Error, "Comparison callouts #{prev.index} and #{curr.index} overlap vertically; " \
                       'set explicit y values or increase shot_height.'
        end
      end
    end

    # One numbered callout in the center gap pointing to before and/or after highlights.
    ComposerCallout = Data.define(:index, :title, :detail, :y, :auto_y, :label_position, :before, :after) do
      def self.parse_all(raw, shot_width:, shot_height:)
        raise Error, 'Comparison callouts must be a non-empty list.' unless raw.is_a?(Array) && !raw.empty?
        if raw.length > ComposerFormat::MAX_CALLOUTS
          raise Error, "Comparison supports at most #{ComposerFormat::MAX_CALLOUTS} callouts."
        end

        callouts = raw.each_with_index.map { |item, i| parse(item, index: i + 1, shot_width:, shot_height:) }
        ComposerCalloutLayout.resolve(callouts, shot_height:)
      end

      def self.parse(raw, index:, shot_width:, shot_height:)
        raise Error, "Comparison callouts[#{index - 1}] must be a JSON object." unless raw.is_a?(Hash)

        before, after = parse_boxes(raw, index:, shot_width:, shot_height:)
        title, detail, label_position = parse_labels(raw, index)
        y = badge_y(raw['y'], [before, after], shot_height:, index:, bounds: extents(label_position, detail))
        new(index:, title:, detail:, y:, auto_y: raw['y'].nil?, label_position:, before:, after:)
      end

      def self.parse_labels(raw, index)
        [PublicationText.single_line(raw['title'], "callouts[#{index - 1}].title"),
         optional_detail(raw['detail'], index), parse_position(raw['label_position'], index)]
      end

      def self.extents(label_position, detail)
        return [detail ? 58 : 40, 14] if label_position == 'above'

        [14, detail ? 66 : 44]
      end

      def self.parse_boxes(raw, index:, shot_width:, shot_height:)
        before = ComposerBox.parse(raw['before'], field: "callouts[#{index - 1}].before", shot_width:, shot_height:)
        after = ComposerBox.parse(raw['after'], field: "callouts[#{index - 1}].after", shot_width:, shot_height:)
        raise Error, "Comparison callouts[#{index - 1}] must set before, after, or both." unless before || after

        [before, after]
      end

      def self.optional_detail(value, index)
        return nil if value.nil? || (value.is_a?(String) && value.strip.empty?)

        PublicationText.single_line(value, "callouts[#{index - 1}].detail")
      end

      def self.badge_y(value, boxes, shot_height:, index:, bounds:)
        top, bottom = bounds
        return ComposerFormat.number(value, "callouts[#{index - 1}].y", min: top, max: shot_height - bottom) unless
          value.nil?

        mids = boxes.compact.map(&:mid_y)
        (mids.sum / mids.length).clamp(top.to_f, (shot_height - bottom).to_f)
      end

      def self.parse_position(value, index)
        pos = value.nil? ? 'below' : value
        return pos if %w[below above].include?(pos)

        raise Error, "Comparison callouts[#{index - 1}].label_position must be below or above."
      end

      def top_extent = self.class.extents(label_position, detail).first
      def bottom_extent = self.class.extents(label_position, detail).last
      def top_y = y - top_extent
      def bottom_y = y + bottom_extent

      def render_svg(shot_width, gap)
        center_x = shot_width + (gap / 2)
        ['      <g>', badge_svg(center_x), *label_svg(center_x), *before_svg(center_x),
         *after_svg(center_x, shot_width + gap), '      </g>'].join("\n")
      end

      private

      def badge_svg(center_x)
        center_y = ComposerFormat.px(y)
        %(        <circle class="badge" cx="#{center_x}" cy="#{center_y}" r="14"/>) +
          %(<text class="num" x="#{center_x}" y="#{center_y}">#{index}</text>)
      end

      def label_svg(center_x)
        title_y, detail_y = label_ys
        escaped = ComposerFormat.escape(title)
        out = [%(        <text x="#{center_x}" y="#{ComposerFormat.px(title_y)}">#{escaped}</text>)]
        if detail
          line = %(        <text class="sub" x="#{center_x}" ) +
                 %(y="#{ComposerFormat.px(detail_y)}">#{ComposerFormat.escape(detail)}</text>)
          out << line
        end
        out
      end

      def label_ys
        return [y + 38, y + 60] if label_position == 'below'

        detail ? [y - 42, y - 20] : [y - 24, y - 24]
      end

      def before_svg(center_x)
        return [] unless before

        [arrow_svg(center_x - 16, before.x + before.width + 4, before.mid_y), rect_svg(before.x, before)]
      end

      def after_svg(center_x, after_left)
        return [] unless after

        left = after_left + ComposerFormat.px(after.x).to_f
        [arrow_svg(center_x + 16, left - 4, after.mid_y), rect_svg(left, after)]
      end

      def arrow_svg(start_x, end_x, end_y)
        %(        <line x1="#{start_x}" y1="#{ComposerFormat.px(y)}" x2="#{ComposerFormat.px(end_x)}" ) +
          %(y2="#{ComposerFormat.px(end_y)}" marker-end="url(#arrow)"/>)
      end

      def rect_svg(left_x, box)
        %(        <rect class="mark" x="#{ComposerFormat.px(left_x)}" y="#{ComposerFormat.px(box.y)}" ) +
          %(width="#{ComposerFormat.px(box.width)}" height="#{ComposerFormat.px(box.height)}" rx="6"/>)
      end
    end
  end
end
