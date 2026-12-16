# frozen_string_literal: true

require_relative 'error'
require_relative 'review_attestation'
require_relative 'publication/agent_post'
require_relative 'publication/publication'
require_relative 'public_comments/cited_comment'
require_relative 'public_comments/github_login'

module Shaka
  # Writes the lines, under its identity line, that name the reviews a reply addresses.
  #
  # The author supplies comment URLs. Provider, model, and effort come from that comment's
  # attestation and round ledger, so a reply cannot name a reviewer the comment does not show.
  # A comment whose prose `comments` withholds contributes its link and author, never its text.
  class ReviewReply
    # GitHub puts a hyphen before an issue-comment id and a review id, and none before a discussion id.
    HYPHENATED = %r{\Ahttps://github\.com/([\w.-]+)/([\w.-]+)/(pull|issues)/(\d+)#(issuecomment|pullrequestreview)-(\d+)\z}
    DISCUSSION = %r{\Ahttps://github\.com/([\w.-]+)/([\w.-]+)/pull/(\d+)#discussion_r(\d+)\z}

    def self.compose(content, github, publisher_note: nil, cited: nil)
      new(content, github, publisher_note:, cited:).compose
    end

    def initialize(content, github, publisher_note: nil, cited: nil)
      raise Error, 'Publication content must be an object.' unless content.is_a?(Hash)

      @content = content
      @github = github
      @cited = cited || PublicComments::CitedComment.new(github)
      validate_content
      @publisher_note = publisher_note
    end

    # The identity line stays first, so a reader sees that an agent wrote the reply before the
    # lines naming the reviews it answers. The hidden mark lets a reader skip those lines exactly.
    def compose
      content = @content.merge('publisher_note' => @publisher_note)
      body = Publication.comment(content)
      lines = lead_lines
      return body if lines.empty?

      identity = PublicationText.publisher_identity(content)
      "#{identity}\n\n#{AgentPost::REVIEWS_MARK}\n#{lines.join("\n")}#{body.delete_prefix(identity)}"
    end

    private

    def validate_content
      unsupported = @content.keys - %w[identity summary reviews]
      return if unsupported.empty?

      raise Error, "Unsupported reply content: #{unsupported.join(', ')}. " \
                   'Use identity, summary, and optional reviews; put explanations in summary.'
    end

    def lead_lines
      urls = @content['reviews']
      return [] if urls.nil?
      raise Error, 'A review reply needs each comment URL it addresses.' unless urls.is_a?(Array) && !urls.empty?

      urls.map { |url| line(url) }
    end

    def line(url)
      raise Error, 'A review reply takes a comment URL, not a typed reviewer identity.' unless url.is_a?(String)

      comment, fragment = located(url)
      Evidence.line(body: @cited.body(comment, fragment), url: url, author: comment.dig('user', 'login'))
    end

    def located(url)
      parts = parsed_url(url)
      raise Error, 'A review comment URL must point at a comment on this pull request.' unless on_pull?(parts)

      _owner, _repo, _path, _number, fragment, id = parts
      found = comments(fragment, id).find { |comment| comment.is_a?(Hash) && comment['id'].to_s == id }
      return [found, fragment] if found

      raise Error, 'The review comment was not found on this pull request.'
    end

    def parsed_url(url)
      if (match = url.match(HYPHENATED))
        match.captures
      elsif (match = url.match(DISCUSSION))
        owner, repo, number, id = match.captures
        [owner, repo, 'pull', number, 'discussion_r', id]
      end
    end

    def on_pull?(parts)
      return false unless parts

      owner, repo, path, number, fragment, = parts
      return false unless "#{owner}/#{repo}".casecmp?(@github.repository) && number.to_i == @github.number
      return true if path == 'pull'

      path == 'issues' && fragment == 'issuecomment'
    end

    def comments(fragment, id)
      case fragment
      when 'issuecomment' then @github.issue_comments
      when 'discussion_r' then [discussion_comment(id)]
      else [@github.review(id)]
      end
    end

    # One request by id. A list stops after its first page, so a later comment looks missing.
    def discussion_comment(id)
      comment = @github.api("repos/#{@github.repository}/pulls/comments/#{id}")
      return comment if comment.is_a?(Hash) &&
                        comment['pull_request_url'].to_s.match?(%r{/pulls/#{@github.number}\z})

      {}
    end

    # One published review comment, read back into the opening line.
    class Evidence
      # A heading or ledger cell is copied into the reply, so it cannot carry Markdown or a mention.
      HEADING = /^\#{1,6} ([A-Za-z0-9][A-Za-z0-9 ._-]*)$/
      TOKEN = /\A[A-Za-z0-9][A-Za-z0-9._+-]*\z/
      # A model may name its route, such as `anthropic/claude-fable-5`.
      MODEL_TOKEN = %r{\A[A-Za-z0-9][A-Za-z0-9._+/-]*\z}
      COLUMNS = %w[Commit Reviewer].freeze
      # The reviewer cell reads `CLI[/MODEL]<br>model MODEL<br>effort EFFORT`; earlier releases wrote PROVIDER/FAMILY.
      MODEL = /\A\s*model (.*)\z/

      def self.line(body:, url:, author: nil) = new(body, url, author).line

      def initialize(body, url, author)
        @body = body
        @url = url
        @author = author
      end

      def line
        evidence = identity
        return response_line unless evidence

        provider, model, effort, sha = evidence
        short = sha ? sha[0, 7] : 'UNKNOWN'
        "Addressed the [#{heading}](#{@url}) by #{provider}/#{model} (#{effort}) on `#{short}`."
      end

      private

      # Hosted reviews and human comments do not publish Shaka's local attestation.
      # Name their GitHub author without inferring execution metadata from prose.
      def response_line
        author = @author if @author.is_a?(String) &&
                            @author.delete_suffix('[bot]').match?(PublicComments::GitHubLogin::PATTERN)
        attribution = author ? " by `#{author}`" : ''
        "Responded to the [#{heading}](#{@url})#{attribution}."
      end

      def heading
        text = @body.each_line.filter_map { |row| row.rstrip.match(HEADING)&.captures&.first }.first&.strip
        text.nil? || text.empty? ? 'review' : text
      end

      def identity
        reading = ReviewAttestation.read_identified(@body)
        return unless reading

        reviewer = reading.reviewer
        model = reviewer.model || ledger_model(reading.head, reviewer)
        [token(reviewer.provider), token(model, MODEL_TOKEN), token(reading.effort), reading.head]
      end

      def ledger_model(sha, reviewer)
        row = ledger_rows.reverse.find { |cells| match_row?(cells, sha, reviewer) }
        row && row[:model]
      end

      def token(value, pattern = TOKEN)
        text = value.to_s.strip
        text.match?(pattern) ? text : 'UNKNOWN'
      end

      def match_row?(cells, sha, reviewer)
        recorded = ReviewAttestation.stored(cells[:reviewer])
        cells[:commit].include?(sha[0, 7]) && !recorded.nil? && ReviewAttestation.same?(recorded, reviewer)
      end

      def ledger_rows
        rows = ledger_table
        return [] if rows.empty?

        indexes = rows.first.each_with_index.to_h
        rows.drop(1).filter_map { |cells| record(cells, indexes) }
      end

      # Comments published before the reviewer cell held the model carry a separate Model column.
      def record(cells, indexes)
        return if cells.all? { |cell| cell.match?(/\A:?-+:?\z/) }
        return if COLUMNS.any? { |name| cells[indexes[name]].nil? }

        reviewer, *settings = cells[indexes['Reviewer']].split('<br>')
        { commit: cells[indexes['Commit']], reviewer: reviewer.to_s.strip, model: model(cells, indexes, settings) }
      end

      def model(cells, indexes, settings)
        return cells[indexes['Model']] if indexes['Model']

        settings.filter_map { |part| part[MODEL, 1] }.first
      end

      # The round ledger is the first table with Commit and Reviewer columns; a reviewed-commits
      # table can precede it. A later table can sit inside an embedded report, so only the first counts.
      def ledger_table
        tables.find { |rows| (COLUMNS - rows.first).empty? } || []
      end

      def tables
        @body.each_line.map { |row| split_cells(row.rstrip) }.chunk_while { |row, after| row && after }
             .map(&:compact).reject(&:empty?)
      end

      def split_cells(row)
        return unless row.start_with?('|') && row.end_with?('|')

        row[1..].chomp('|').split(/(?<!\\)\|/, -1).map { |cell| unescape(cell) }
      end

      def unescape(cell) = cell.strip.gsub(/\\([\\|])/, '\1').strip
    end
  end
end
