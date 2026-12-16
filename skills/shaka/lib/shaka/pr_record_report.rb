# frozen_string_literal: true

require 'json'
require 'optparse'
require_relative 'error'
require_relative 'merged_pulls'
require_relative 'pr_record_report/markdown'
require_relative 'pr_record_report/not_verified'

module Shaka
  # Writes one record per merged pull request from what its description carries. This first part of the
  # report in internal/adr/0010-retrospective-over-merged-prs.md reads only the Not verified claim.
  module PrRecordReport
    OPERATIONS = %w[report].freeze
    USAGE = 'Usage: shaka pr-record report --repository OWNER/REPO --since YYYY-MM-DD [--until YYYY-MM-DD] ' \
            '[--limit N] [--format markdown|json]'

    module_function

    def run(arguments, fetch: MergedPulls.method(:fetch))
      options = MergedPulls.parse(arguments.dup, OPERATIONS, USAGE)
      puts options[:help] || render(options, fetch.call(options))
      0
    rescue Error, OptionParser::ParseError, ArgumentError, SystemCallError, JSON::ParserError => e
      warn "shaka pr-record: #{e.message}"
      1
    end

    def render(options, pulls)
      report = report(options, pulls)
      options[:format] == 'json' ? JSON.pretty_generate(report) : Markdown.call(report)
    end

    # A pull request from a fork is skipped, because its author can edit what the description says.
    def report(options, pulls)
      own = pulls.reject { |pull| pull['isCrossRepository'] }
      records = own.map { |pull| record(pull) }.sort_by { |record| record.values_at('merged_at', 'number') }
      { **search(options, pulls.size), 'forks_skipped' => pulls.size - own.size, 'records' => records }
    end

    def search(options, found)
      { 'repository' => options[:repository], 'since' => options[:since].iso8601,
        'until' => options[:until]&.iso8601, 'merged_pull_requests' => found, 'limit' => options[:limit],
        'truncated' => MergedPulls.truncated?(found, options) }
    end

    def record(pull)
      { 'number' => pull['number'], 'url' => pull['url'], 'merged_at' => pull['mergedAt'],
        **NotVerified.read(pull['body']) }
    end
  end
end
