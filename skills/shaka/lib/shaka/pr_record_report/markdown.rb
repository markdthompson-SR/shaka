# frozen_string_literal: true

require_relative '../merged_pulls'

module Shaka
  module PrRecordReport
    # Lists each open claim with the pull request that left it, so a maintainer can choose which to follow up.
    module Markdown
      module_function

      def call(report)
        groups = report['records'].group_by { |record| record['status'] }
        claims, proved, unknown = ['claim', 'proved', NotVerified::UNKNOWN].map { |key| groups.fetch(key, []) }
        [heading(report, claims.size, proved.size, unknown.size), list(claims),
         unreadable(unknown)].compact.join("\n\n")
      end

      def list(claims)
        claims.map { |record| claim(record) }.join("\n") unless claims.empty?
      end

      def heading(report, claims, proved, unknown)
        "## Not verified in #{report['repository']}, #{report['since']} to #{report['until'] || 'now'}\n\n" \
          "Of #{report['merged_pull_requests']} merged pull requests, #{claims} left a claim unproven, " \
          "#{proved} reported no unproven claim, #{unknown} could not be read (UNKNOWN), " \
          "and #{report['forks_skipped']} came from forks and were skipped.#{truncated(report)} " \
          'Each claim is quoted from its description; a later change may already have proved it.'
      end

      def truncated(report) = MergedPulls.truncation_note(report)

      # A pull request that showed several lines under the label lists each on its own line beneath it.
      def claim(record)
        first, *rest = record['not_verified']
        head = "- [##{record['number']}](#{record['url']}), merged #{record['merged_at'][0, 10]}"
        rest.empty? ? "#{head}: #{first}" : [head, first, *rest].join("\n  - ")
      end

      def unreadable(records)
        return if records.empty?

        "UNKNOWN: #{records.map { |record| "[##{record['number']}](#{record['url']})" }.join(', ')}"
      end
    end
  end
end
