# frozen_string_literal: true

require 'date'
require 'json'
require 'open3'
require 'optparse'
require_relative 'error'

module Shaka
  # Finds the pull requests merged in a date range, for the reports that read what their descriptions carry.
  module MergedPulls
    FIELDS = 'number,url,createdAt,mergedAt,isCrossRepository,body'
    REPOSITORY = %r{\A[\w.-]+/[\w.-]+\z}

    module_function

    # The usage line names the calling command, so a mistake there shows that command's own options.
    def parse(arguments, operations, usage)
      raise Error, usage unless operations.include?(arguments.shift)

      options = { limit: 200, format: 'markdown' }
      parser(options, usage).parse!(arguments)
      return options if options[:help]
      raise Error, usage unless options[:repository].to_s.match?(REPOSITORY) && options[:since]

      options
    end

    def parser(options, usage)
      OptionParser.new(usage) do |parser|
        parser.on('-h', '--help', 'Show usage') { options[:help] = parser.to_s }
        parser.on('--repository REPO') { |value| options[:repository] = value }
        dates(parser, options)
        parser.on('--limit N', Integer) { |value| options[:limit] = value }
        parser.on('--format FORMAT', %w[markdown json]) { |value| options[:format] = value }
      end
    end

    def dates(parser, options)
      %i[since until].each { |key| parser.on("--#{key} DATE") { |value| options[key] = Date.iso8601(value) } }
    end

    # A search that returned as many as it was allowed to may have left some out. GitHub's search returns
    # at most SEARCH_CAP pull requests, whatever --limit asks for.
    SEARCH_CAP = 1000

    def truncated?(count, options) = count >= [options[:limit].to_i, SEARCH_CAP].min

    # What a reader of a report should do when its search stopped early; nil when it did not.
    def truncation_note(report)
      return unless report['truncated']

      if report['limit'] >= SEARCH_CAP
        " GitHub's search stopped at #{SEARCH_CAP} pull requests; narrow the dates."
      else
        " The search stopped at the --limit of #{report['limit']}; raise it to include more."
      end
    end

    def fetch(options, fields: FIELDS)
      search = "merged:#{options[:since]}..#{options[:until] || '*'}"
      output, error, status = Open3.capture3('gh', 'pr', 'list', '--repo', options[:repository], '--state', 'merged',
                                             '--search', search, '--limit', options[:limit].to_s, '--json', fields)
      raise Error, "gh pr list failed: #{error.strip}" unless status.success?

      JSON.parse(output)
    end
  end
end
