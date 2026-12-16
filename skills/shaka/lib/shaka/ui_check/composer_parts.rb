# frozen_string_literal: true

require 'cgi/escape'
require_relative '../error'
require_relative '../publication/text'

module Shaka
  module UiCheck
    # Numeric, range, and HTML escaping helpers for before/after comparison composition.
    module ComposerFormat
      MAX_CALLOUTS = 12

      module_function

      def escape(text) = CGI.escapeHTML(text.to_s)

      def px(value)
        rounded = value.round(2)
        rounded == rounded.to_i ? rounded.to_i.to_s : format('%.2f', rounded).sub(/0+\z/, '').delete_suffix('.')
      end

      def margin(value)
        rounded = value.round(2)
        rounded.zero? ? '0' : "-#{px(rounded)}px"
      end

      def number(value, field, min: nil, max: nil, strict_min: false)
        raise Error, "Comparison #{field} must be a finite number." unless value.is_a?(Numeric) && value.finite?

        check_min(value, field, min, strict_min)
        raise Error, "Comparison #{field} must be <= #{max}." if max && value > max

        value
      end

      def check_min(value, field, min, strict)
        return unless min

        op = strict ? :> : :>=
        raise Error, "Comparison #{field} must be #{op} #{min}." unless value.public_send(op, min)
      end

      def integer(value, field, range:, default:)
        return default if value.nil?
        raise Error, "Comparison #{field} must be an integer between #{range.begin} and #{range.end}." unless
          value.is_a?(Integer) && range.cover?(value)

        value
      end
    end

    # Reads PNG dimensions and validates IHDR, non-empty IDAT, and IEND chunk framing.
    module ComposerImage
      SIGNATURE = "\x89PNG\r\n\x1A\n".b.freeze

      module_function

      def png_dimensions(bytes)
        return nil unless bytes.bytesize >= 33 && bytes.start_with?(SIGNATURE)
        return nil unless bytes.byteslice(8, 8) == "\x00\x00\x00\rIHDR".b && valid_png_chunks?(bytes)

        size = bytes.byteslice(16, 8).unpack('NN')
        size if size.all?(&:positive?)
      end

      def valid_png_chunks?(bytes)
        pos = 8
        saw_idat = false
        while pos + 12 <= bytes.bytesize
          len, type = bytes.byteslice(pos, 8).unpack('Na4')
          return false if (pos += 12 + len) > bytes.bytesize
          return saw_idat && len.zero? if type == 'IEND'.b

          saw_idat ||= type == 'IDAT'.b && len.positive?
        end
        false
      end
    end

    # One side (before or after) with an embedded PNG data URI and CSS crop geometry.
    ComposerSide = Data.define(:role, :path, :data_uri, :label, :caption, :alt, :image_width, :crop_x, :crop_y) do
      def self.parse(raw, role:, shot_width:, base_dir:)
        raise Error, "Comparison #{role} must be a JSON object." unless raw.is_a?(Hash)

        caption = PublicationText.single_line(raw['caption'], "#{role}.caption")
        alt = raw['alt'].nil? ? caption : PublicationText.single_line(raw['alt'], "#{role}.alt")
        path, data_uri, size = read_image(raw['image'], role:, base_dir:)
        new(role:, path:, data_uri:, caption:, alt:,
            label: PublicationText.single_line(raw['label'], "#{role}.label"),
            **crop_args(raw, role, shot_width, size))
      end

      def self.crop_args(raw, role, shot_width, size)
        width = raw['image_width']
        img_w = width.nil? ? shot_width : ComposerFormat.number(width, "#{role}.image_width", min: 0, strict_min: true)
        crop_x = ComposerFormat.number(raw.fetch('crop_x', 0), "#{role}.crop_x", min: 0)
        crop_y = ComposerFormat.number(raw.fetch('crop_y', 0), "#{role}.crop_y", min: 0)
        check_visible_crop(role:, img_w:, crop_x:, crop_y:, size:)
        { image_width: img_w, crop_x:, crop_y: }
      end

      def self.check_visible_crop(role:, img_w:, crop_x:, crop_y:, size:)
        img_w_px = ComposerFormat.px(img_w).to_f
        raise Error, "Comparison #{role}.image_width must round to > 0px." unless img_w_px.positive?
        unless ComposerFormat.px(crop_x).to_f < img_w_px
          raise Error, "Comparison #{role}.crop_x must be < #{role}.image_width (#{ComposerFormat.px(img_w)})."
        end

        check_visible_height(role:, img_w_px:, crop_y:, size:)
      end

      def self.check_visible_height(role:, img_w_px:, crop_y:, size:)
        displayed_h = img_w_px * size.last.to_f / size.first
        crop_y_px = ComposerFormat.px(crop_y).to_f
        return if displayed_h.round(2).positive? && crop_y_px < [displayed_h, displayed_h.round(2)].min

        raise Error, "Comparison #{role}.crop_y must be < displayed height (#{ComposerFormat.px(displayed_h)})."
      end

      def self.read_image(value, role:, base_dir:)
        raw = PublicationText.single_line(value, "#{role}.image")
        path = File.absolute_path?(raw) ? raw : File.join(base_dir, raw)
        raise Error, "Comparison #{role}.image must be a readable PNG file: #{path}" unless
          File.extname(path).casecmp?('.png') && File.file?(path) && File.readable?(path)

        decode_image(path, role)
      end

      def self.decode_image(path, role)
        bytes = File.binread(path)
        size = ComposerImage.png_dimensions(bytes)
        return [File.realpath(path), "data:image/png;base64,#{[bytes].pack('m0')}", size] if size

        raise Error, "Comparison #{role}.image has an unreadable or truncated PNG container: #{path}"
      end

      def render_div
        prefix = role == 'before' ? 'Before' : 'After'
        style = "width: #{ComposerFormat.px(image_width)}px; " \
                "margin: #{ComposerFormat.margin(crop_y)} 0 0 #{ComposerFormat.margin(crop_x)}"
        %(<div class="shot #{role}"><img src="#{data_uri}" alt="#{prefix}: #{ComposerFormat.escape(alt)}" ) +
          %(style="#{style}"></div>)
      end
    end

    # One pane-local highlight rectangle inside the before or after shot.
    ComposerBox = Data.define(:x, :y, :width, :height) do
      def self.parse(raw, field:, shot_width:, shot_height:)
        return nil if raw.nil?
        raise Error, "Comparison #{field} must be a JSON object." unless raw.is_a?(Hash)

        box = new(x: ComposerFormat.number(raw['x'], "#{field}.x", min: 0, max: shot_width),
                  y: ComposerFormat.number(raw['y'], "#{field}.y", min: 0, max: shot_height),
                  width: ComposerFormat.number(raw['width'], "#{field}.width", min: 0, strict_min: true),
                  height: ComposerFormat.number(raw['height'], "#{field}.height", min: 0, strict_min: true))
        check_bounds(box, field:, shot_width:, shot_height:)
      end

      def self.check_bounds(box, field:, shot_width:, shot_height:)
        check_positive_size(box, field)
        check_axis(box.x, box.width, shot_width, field, 'shot_width')
        check_axis(box.y, box.height, shot_height, field, 'shot_height')
        box
      end

      def self.check_positive_size(box, field)
        %i[width height].each do |dim|
          next if ComposerFormat.px(box.public_send(dim)).to_f.positive?

          raise Error, "Comparison #{field}.#{dim} must round to > 0px."
        end
      end

      def self.check_axis(origin, span, limit, field, name)
        rounded = ComposerFormat.px(origin).to_f + ComposerFormat.px(span).to_f
        return if origin + span <= limit && rounded <= limit

        raise Error, "Comparison #{field} extends past #{name} (#{limit})."
      end

      def mid_y = y + (height / 2.0)
    end
  end
end
