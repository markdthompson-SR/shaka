# frozen_string_literal: true

require 'json'
require 'optparse'
require_relative 'error'
require_relative 'merged_pulls'
require_relative 'timings_report/aggregate'
require_relative 'timings_report/markdown'
require_relative 'timings_report/pull_row'

module Shaka
  # Adds up the timings that merged pull requests carry in their timings comments or descriptions, so a
  # retrospective can rank where delivery time goes across many pull requests and see whether it shrinks week by week.
  module TimingsReport
    OPERATIONS = %w[report].freeze
    USAGE = 'Usage: shaka timings report --repository OWNER/REPO --since YYYY-MM-DD [--until YYYY-MM-DD] ' \
            '[--limit N] [--format markdown|json]'

    module_function

    # The timings comment a description links carries the hidden timing lines since they moved there.
    FIELDS = "#{MergedPulls::FIELDS},comments,author".freeze

    def run(arguments, fetch: ->(options) { MergedPulls.fetch(options, fields: FIELDS) })
      options = MergedPulls.parse(arguments.dup, OPERATIONS, USAGE)
      puts options[:help] || render(options, fetch.call(options))
      0
    rescue Error, OptionParser::ParseError, ArgumentError, SystemCallError, JSON::ParserError => e
      warn "shaka timings: #{e.message}"
      1
    end

    def render(options, pulls)
      report = Aggregate.call(pulls.filter_map { |pull| PullRow.call(pull) }, pulls.size, options)
      options[:format] == 'json' ? JSON.pretty_generate(report) : Markdown.call(report)
    end
  end
end
