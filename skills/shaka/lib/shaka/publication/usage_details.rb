# frozen_string_literal: true

require 'json'
require_relative '../error'
require_relative '../usage/usage_records'
require_relative 'text'
require_relative 'usage_rows'
require_relative 'usage_pricing'

module Shaka
  # Checks each usage column is the flat, single-line record `shaka usage --format json` prints.
  module UsageColumnCheck
    KEYS = %w[label provider model routed effort credits usd input cached_input output reasoning_output
              cache_writes].freeze

    private

    def columns(value)
      raise Error, 'Publication usage record columns must be a list.' unless value.is_a?(Array)
      raise Error, 'Publication usage record columns must include at least one column.' if value.empty?

      value.map.with_index { |column, index| column_cells(column, index) }
    end

    def column_cells(column, index)
      raise Error, "Publication usage column #{index + 1} must be an object." unless column.is_a?(Hash)

      column_keys(column, index)
      KEYS.to_h { |key| [key, cell(column, key, index)] }
    end

    def column_keys(column, index)
      missing = KEYS - column.keys
      extra = column.keys - KEYS
      return if missing.empty? && extra.empty?

      problem = missing.empty? ? "unknown fields: #{extra.join(', ')}" : "missing fields: #{missing.join(', ')}"
      raise Error, "Publication usage column #{index + 1} has #{problem}."
    end

    def cell(column, key, index)
      value = column[key]
      unless value.is_a?(String) && !value.strip.empty? && !value.match?(/[\r\n]/)
        raise Error, "Publication usage column #{index + 1} #{key} must be single-line nonempty text."
      end

      text = value.strip
      # These two sequences would close the comment that keeps a record's columns.
      raise Error, "Publication usage column #{index + 1} #{key} must not close a comment." if text.match?(/--!?>/)
      # Kept raw in the hidden record, a tag here would fail the carry shape check and drop the report.
      raise Error, "Publication usage column #{index + 1} #{key} must not contain < or >." if text.match?(/[<>]/)

      text
    end
  end

  # Marks the cost outside the disclosure so a usage-only refresh can update it too.
  module UsageEstimate
    MARKER = '<!-- shaka:estimated-cost -->'
    BLOCK = /^#{Regexp.escape(MARKER)}\n\*\*Estimated (?:token costs|cost):\*\* [^\n]*$/
    BOUNDARY = /^#{Regexp.escape(MARKER)}\r?\n/

    def self.markdown(detail) = "#{MARKER}\n**Estimated token costs:** #{detail.fetch('estimate')}"
    def self.refresh(region, detail) = region.sub(BLOCK) { markdown(detail) }
    def self.metrics(region) = region.split(BOUNDARY, 2)[1]
  end

  # Flags a total that does not count a fully priced implementation report.
  module UsageImplementationGap
    private

    # Review spend alone must not read as the PR's total, so a total without a priced
    # implementation report says so; a sum of nothing stays UNKNOWN, never $0. Shared
    # planning may hold implementation work, but its roles are not read, so it is flagged too.
    def estimate(rows, columns)
      total = rows.summary&.delete_suffix(' estimated')
      return 'UNKNOWN' unless total

      implementation_counted?(columns) ? total : "#{total.delete_suffix('+')}+ (implementation cost UNKNOWN)"
    end

    # A report from before the table is listed below it and not counted in the total.
    def implementation_counted?(columns)
      implementation = columns.select { |column| column['contribution'] == 'implementation' }
      earlier = earlier_reports.any? do |block|
        UsageRecords.text_records(block).any? { |record| record['contribution'] == 'implementation' }
      end
      implementation.any? && implementation.all? { |column| UsageRows.priced?(column['usd']) } && !earlier
    end
  end

  # Renders the PR usage table so every host publishes the same rows and alignment.
  class UsageDetails
    # Hand-written notes are what made each host publish a different shape.
    def self.refuse_free_form!(items)
      return unless items.any? { |item| item.is_a?(Hash) && UsageDetails.usage_summary?(item['summary']) }

      raise Error, 'Publication usage must be supplied as the usage object, not a details item.'
    end

    include UsageColumnCheck
    include UsageImplementationGap

    SUMMARY = 'Usage and cost'
    GUIDE = '[Understand the columns and accounting rules](https://shaka.shakacode.com/docs/reference/usage-and-cost).'
    REQUIRED = %w[note records].freeze
    OPTIONAL = %w[carried].freeze
    # Each record's columns ride in a comment, so a later publish can put them back in the table.
    HIDDEN = /^<!-- usage-columns (.*) -->$/

    def self.usage_summary?(summary) = summary.to_s.match?(/usage/i)

    def initialize(spec)
      @spec = spec
    end

    def detail(include_records: true)
      checked
      columns = @records.flat_map { |entry| hosted(entry['columns'], entry['identity']) } + carried_columns
      rows = UsageRows.new(columns, earlier: earlier_reports.any?)
      { 'summary' => SUMMARY, 'body' => body(rows, include_records:), 'estimate' => estimate(rows, columns) }
    end

    private

    def body(rows, include_records: true)
      parts = [rows.table, rows.legend, GUIDE, UsagePricing.details(pricing_pairs)]
      parts << UsagePricing.concise(@note) unless @note.empty?
      parts.concat(earlier_reports)
      parts.concat(record_blocks) if include_records
      parts.compact.join("\n\n")
    end

    def checked
      raise Error, 'Publication usage must be an object.' unless @spec.is_a?(Hash)

      refuse_keys(@spec.keys - (REQUIRED + OPTIONAL), 'has unknown fields')
      refuse_keys(REQUIRED - @spec.keys, 'is missing fields')
      @note = note(@spec['note'])
      @carried = carried_blocks
      @records = records
    end

    def refuse_keys(keys, problem)
      raise Error, "Publication usage #{problem}: #{keys.join(', ')}." unless keys.empty?
    end

    def note(value)
      raise Error, 'Publication usage note must be text.' unless value.is_a?(String)

      # The same checks as a record's note keep this one from closing the usage disclosure.
      UsagePricing.checked(value).to_s
    end

    # Carry sets this from the published body; a record's columns join the table,
    # and a report from before the table existed stays below it as it was.
    def carried_blocks
      return [] unless @spec.key?('carried')

      value = @spec['carried']
      raise Error, 'Publication usage carried must be text.' unless value.is_a?(String)

      text = PublicationText.checked(value.strip, 'usage carried')
      text.to_enum(:scan, UsageRecords::BLOCK).map { Regexp.last_match[0] }
    end

    def carried_columns
      @carried.flat_map do |block|
        hidden = block[HIDDEN, 1]
        hidden ? hosted(columns(parse_hidden(hidden)), UsageRecords.text_records(block).first) : []
      end
    end

    # Hosts count input differently, so rows only combine reports from one host.
    # The contribution orders the rows; neither key reaches the hidden record.
    def hosted(columns, identity)
      unless identity
        raise Error,
              'A carried usage record has an unreadable identity; restore or remove it in the PR body.'
      end

      columns.map { |column| column.merge(identity.slice('host', 'contribution')) }
    end

    def parse_hidden(text)
      JSON.parse(text)
    rescue JSON::ParserError
      raise Error, 'A carried usage record has unreadable columns; restore or remove it in the PR body.'
    end

    def earlier_reports = @carried.grep_v(HIDDEN)

    # One [label, note] pair per shown report, fresh and carried alike.
    def pricing_pairs
      fresh = @records.flat_map { |entry| entry['columns'].map { |column| [column['label'], entry['note']] } }
      carried = @carried.grep(HIDDEN).flat_map do |block|
        note = UsagePricing.from_block(block)
        columns(parse_hidden(block[HIDDEN, 1])).map { |column| [column['label'], note] }
      end
      fresh + carried
    end

    # Every row comes from a record, so a later publish can carry what this one showed.
    def records
      value = @spec['records']
      unless value.is_a?(Array) && !value.empty?
        raise Error, 'Publication usage records must be a list with at least one record.'
      end

      # A record copied twice is one report, as carry treats one identity; counting it twice would
      # double its cost.
      value.map { |fields| record_entry(fields) }.uniq { |entry| entry['identity'] }
    end

    def record_entry(fields)
      raise Error, 'Publication usage record must be an object.' unless fields.is_a?(Hash)

      copied = fields.dup
      nested = copied.delete('columns')
      note = UsagePricing.checked(copied.delete('note'))
      { 'identity' => UsageRecordCarry.identity!(copied), 'columns' => columns(nested), 'note' => note }
    end

    # Carried record blocks stay hidden and keep their identity and columns, so the next publish can read
    # them again. Only where each note is written in full may move.
    def record_blocks
      fresh = @records.map do |entry|
        hidden = ["<!-- usage-columns #{JSON.generate(entry['columns'])} -->", UsagePricing.hidden(entry['note'])]
        "#{UsageRecords.begin_mark(entry['identity'])}\n#{hidden.compact.join("\n")}\n#{UsageRecords::END_MARK}"
      end
      UsagePricing.shared(@carried.grep(HIDDEN) + fresh)
    end
  end
end
