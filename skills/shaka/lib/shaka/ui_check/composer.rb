# frozen_string_literal: true

require 'fileutils'
require_relative '../error'
require_relative '../publication/text'
require_relative 'composer_callout'
require_relative 'composer_parts'

module Shaka
  module UiCheck
    # Builds a standalone before/after comparison HTML file from before-after-template.html
    # and a JSON spec using pane-local coordinates, ready to screenshot in a browser.
    module Composer
      TEMPLATE = File.expand_path('../../../references/before-after-template.html', __dir__)
      GAP = 240
      PADDING = 16
      DEFAULT_SHOT_WIDTH = 390
      DEFAULT_SHOT_HEIGHT = 620
      SHOT_WIDTH_RANGE = 200..420
      SHOT_HEIGHT_RANGE = 100..2400
      HEADER_COMMENT = /\n<!--\n.*?\n-->\n/m
      CALLOUTS_BLOCK = /<!-- shaka:callouts:begin -->.*?<!-- shaka:callouts:end -->/m
      BEFORE_IMG = %r{<div class="shot before"><img [^>]+></div>}
      AFTER_IMG = %r{<div class="shot after"><img [^>]+></div>}

      PLACEHOLDER = /\{\{[A-Z0-9_]+\}\}/

      BEFORE_SLOT = '<!-- shaka:slot:before -->'
      AFTER_SLOT = '<!-- shaka:slot:after -->'
      CALLOUTS_SLOT = '<!-- shaka:slot:callouts -->'

      module_function

      def call(spec:, output:, base_dir: Dir.pwd, spec_path: nil)
        raise Error, 'Comparison spec must be a JSON object.' unless spec.is_a?(Hash)

        parts = parse_spec(spec, base_dir:)
        inputs = [parts[:before].path, parts[:after].path, spec_path, TEMPLATE].compact
        written = write_output(output, fill_template(parts), protected_paths: inputs)
        summary(written, parts)
      end

      def parse_spec(spec, base_dir:)
        shot_width = ComposerFormat.integer(spec['shot_width'], 'shot_width', range: SHOT_WIDTH_RANGE,
                                                                              default: DEFAULT_SHOT_WIDTH)
        shot_height = ComposerFormat.integer(spec['shot_height'], 'shot_height', range: SHOT_HEIGHT_RANGE,
                                                                                 default: DEFAULT_SHOT_HEIGHT)
        { shot_width:, shot_height:, viewport: PublicationText.single_line(spec['viewport'], 'viewport'),
          before: ComposerSide.parse(spec['before'], role: 'before', shot_width:, base_dir:),
          after: ComposerSide.parse(spec['after'], role: 'after', shot_width:, base_dir:),
          callouts: ComposerCallout.parse_all(spec['callouts'], shot_width:, shot_height:) }
      end

      def fill_template(parts)
        html = File.read(TEMPLATE, encoding: 'UTF-8').sub(HEADER_COMMENT, "\n")
        slotted = mark_slots(replace_dimensions(html, parts))
        fill_slots(replace_text(slotted, parts), parts)
      end

      def mark_slots(html)
        raise Error, 'Comparison template is missing callout markers.' unless html.match?(CALLOUTS_BLOCK)

        html.sub(BEFORE_IMG, BEFORE_SLOT).sub(AFTER_IMG, AFTER_SLOT).sub(CALLOUTS_BLOCK, CALLOUTS_SLOT)
      end

      def fill_slots(html, parts)
        rendered = parts[:callouts].map { |callout| callout.render_svg(parts[:shot_width], GAP) }.join("\n")
        html.sub(BEFORE_SLOT) { parts[:before].render_div }
            .sub(AFTER_SLOT) { parts[:after].render_div }
            .sub(CALLOUTS_SLOT) { rendered }
      end

      def replace_dimensions(html, parts)
        html.sub('--shot-w: 390px; --shot-h: 620px;',
                 "--shot-w: #{parts[:shot_width]}px; --shot-h: #{parts[:shot_height]}px;")
      end

      def replace_text(html, parts)
        values = { '{{BASE_REVISION_OR_STATE}}' => parts[:before].label, '{{VIEWPORT_AND_ROUTE}}' => parts[:viewport],
                   '{{HEAD_REVISION_OR_STATE}}' => parts[:after].label, '{{BEFORE_CAPTION}}' => parts[:before].caption,
                   '{{AFTER_CAPTION}}' => parts[:after].caption }
        html.gsub(PLACEHOLDER) do |token|
          raise Error, "Comparison template contains unknown placeholder #{token}." unless values.key?(token)

          ComposerFormat.escape(values.fetch(token))
        end
      end

      def write_output(output, html, protected_paths:)
        path = PublicationText.single_line(output, 'output')
        check_output_target(path, protected_paths)
        FileUtils.mkdir_p(File.dirname(path))
        check_output_target(path, protected_paths)
        File.write(path, html, encoding: 'UTF-8')
        File.realpath(path)
      rescue SystemCallError => e
        raise Error, "Comparison HTML could not be written: #{e.message}"
      end

      def check_output_target(path, protected_paths)
        raise Error, "Comparison output must not be a symlink: #{path}" if File.symlink?(path)
        return unless protected_paths.any? { |input| same_file?(path, input) }

        raise Error, "Comparison output must not overwrite an input file: #{path}"
      end

      def same_file?(output, input)
        File.exist?(output) && File.exist?(input) && File.identical?(output, input)
      end

      def summary(output, parts)
        { 'html' => output, 'stage_width' => (2 * parts[:shot_width]) + GAP + (2 * PADDING),
          'shot_width' => parts[:shot_width], 'shot_height' => parts[:shot_height],
          'callouts' => parts[:callouts].length }
      end
    end
  end
end
