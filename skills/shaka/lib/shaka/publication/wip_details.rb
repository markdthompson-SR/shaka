# frozen_string_literal: true

require_relative '../error'
require_relative 'text'
require_relative 'provenance'
require_relative 'wip_metadata'
require_relative '../hosts/codex_wake'

module Shaka
  # Renders the WIP Details note as one table, so every host publishes the same fields in the same shape.
  class WipDetails
    SUMMARY = 'WIP Details'
    # The chat locators hosts publish that open the app directly get the Chat link copy block: a Claude Code
    # session link or a Codex thread whose id passes the session reader's check.
    CLAUDE_LINK = %r{\A(?i:claude://claude\.ai)/epitaxy/local_\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z}
    CODEX_LINK = %r{\A(?i:codex://)threads/(?<id>.+)\z}
    # Host labels may include spaces (such as "Claude Code desktop") but never Markdown delimiters or backticks.
    SAFE_HOST = /\A[A-Za-z0-9][A-Za-z0-9 ._-]{0,79}\z/
    FIELDS = {
      'owner' => 'Owner',
      'task' => 'Chat name',
      'thread' => 'Chat link',
      'last_observed_activity' => 'Last observed activity',
      'revision' => 'Revision',
      'workspace' => 'Workspace',
      'unfinished_work' => 'Unfinished work',
      'stopped_because' => 'Stopped because',
      'merge_authority' => 'Merge authority',
      'state' => 'State',
      'next_action' => 'Next action'
    }.freeze

    # Shared with handoff, which reads the final GitHub note rather than trusting publication inputs.
    def self.owner_error(value)
      return if value == 'UNKNOWN'

      parts = value.to_s.split('·', -1).map(&:strip)
      return if parts.length == 3 && parts.none?(&:empty?) && !value.to_s.match?(/[\r\n]/)

      'WIP Owner must be machine alias · host · owner tag; use UNKNOWN for unavailable information.'
    end

    def self.refuse_free_form!(items)
      return unless items.any? { |item| item.is_a?(Hash) && item['summary'].to_s.strip.casecmp?(SUMMARY) }

      raise Error, 'Publication WIP Details must be supplied as the wip object, not a details item.'
    end

    def initialize(spec, path_redaction: nil, session: {})
      @spec = spec
      @path_redaction = path_redaction
      @session = session
    end

    def detail
      @detail ||= { 'summary' => SUMMARY, 'body' => "#{table}\n\n#{@collection}" }
    end

    # The published chat link, or nil when it is not a Claude or Codex chat address.
    def chat_link
      detail
      value = @spec['thread'].strip
      return value if value.match?(CLAUDE_LINK)

      id = value[CODEX_LINK, :id]
      value if id&.match?(CodexWake::THREAD)
    end

    # The published chat name for the copy block, or nil when UNKNOWN, contains an HTML comment, or cannot sit
    # in a safe code fence. Antigravity's FTS5 search rejects standalone punctuation tokens such as `·`, so
    # its standalone copy blocks keep tokens containing a letter or digit while WIP Details keeps the raw title.
    def chat_name
      detail
      raw = @spec['task'].strip
      return if raw == 'UNKNOWN' || raw.include?('<!--')

      value = antigravity_host? ? raw.split.grep(/\p{Alnum}/).join(' ') : raw
      value if fence_safe?(value)
    end

    # The owner's machine alias for the chat link/name label, or nil when it is UNKNOWN or not a plain alias token,
    # so free text cannot reach the bold label. The token has no backtick, so a code span shows it literally.
    def machine
      detail
      name = @spec['owner'].split('·').first.strip
      name if name != 'UNKNOWN' && name.match?(ExecutionProvenance::SAFE_VALUE)
    end

    # The owner's coding host for the chat name label, or nil when it is UNKNOWN or not a plain host label.
    def host
      detail
      name = @spec['owner'].split('·')[1]&.strip
      name if name && name != 'UNKNOWN' && name.match?(SAFE_HOST)
    end

    private

    def antigravity_host? = host&.match?(/\AAntigravity(?:\z| )/) || false

    def fence_safe?(value)
      !value.empty? && !value.start_with?('~~~') && !(value.include?('```') && value.include?('~~~'))
    end

    def table
      rows = validated.map { |key, value| [FIELDS.fetch(key), value] }
      ([%w[Field Value], %w[--- ---]] + rows).map { |row| "| #{row.join(' | ')} |" }.join("\n")
    end

    def validated
      raise Error, 'Publication wip must be an object.' unless @spec.is_a?(Hash)

      refuse_keys(@spec.keys - FIELDS.keys, 'has unknown fields')
      refuse_keys(FIELDS.keys - @spec.keys, 'is missing fields', '; use UNKNOWN')
      checked_owner(FIELDS.keys.to_h { |key| [key, cell(key)] })
    end

    def checked_owner(cells)
      problem = self.class.owner_error(cells.fetch('owner'))
      raise Error, problem if problem

      @collection = WipMetadata.record(cells.fetch('owner'), cells.fetch('thread'), **session_arguments)
      cells
    end

    def refuse_keys(keys, problem, advice = '')
      raise Error, "Publication wip #{problem}: #{keys.join(', ')}#{advice}." unless keys.empty?
    end

    def session_arguments
      { environment: @session[:environment], disclosure: @session[:disclosure], host_name: @session[:host_name],
        previous: @session[:previous] || previous_note }
    end

    def previous_note
      body = @session[:pull].is_a?(Hash) ? @session[:pull]['body'] : nil
      return {} unless body

      { 'owner' => Handoff::WipNote.value(body, 'owner'), 'thread' => Handoff::WipNote.value(body, 'thread') }
    end

    def cell(key)
      return @path_redaction if @path_redaction && key == 'workspace'

      value = @spec[key]
      unless value.is_a?(String) && !value.strip.empty? && !value.match?(/[\r\n]/)
        raise Error, "Publication wip #{key} must be single-line nonempty text."
      end

      PublicationText.table_cell(value.strip)
    end
  end
end
