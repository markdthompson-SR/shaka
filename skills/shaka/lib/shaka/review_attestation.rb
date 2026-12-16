# frozen_string_literal: true

require 'json'
require_relative 'error'
require_relative 'review_attestation/reviewer_names'

module Shaka
  # Writes and reads the closing REVIEWED line of a local review report and the shaka:local-reviewers
  # marker under a review comment's title, and owns how reviewers are compared. The packaged
  # Claude workflow reads both with jq; test/fixtures/review_evidence.yml records the readings every
  # reader must share.
  module ReviewAttestation
    extend ReviewerNames

    Reviewer = ReviewerNames::Reviewer
    VALUE = ReviewerNames::VALUE

    # Only a report's last non-blank line can match, so a quoted or earlier line never counts.
    LINE = /(?:\A|\n)REVIEWED ([0-9a-f]{40}) BY ([^\n]+?) EFFORT (\S+) FINDINGS (\d+)\s*\z/
    # The effort and count a report closes with, read where the whole line was already checked.
    CLOSING = /EFFORT (\S+) FINDINGS (\d+)\s*\z/
    # The labeled reviewer between BY and EFFORT. No value holds a space, so a `/` in a model is plain text.
    LABELED = %r{\A([A-Za-z0-9-]+)(?: MODEL ([^\s#]+))? PROVIDER ([^\s/]+)\z}
    # How a prompt or refusal names the line it expects.
    FORMAT = 'REVIEWED <head> BY <cli> [MODEL <model>] PROVIDER <company> EFFORT <effort> FINDINGS <n>'
    # The marker line in a header pattern; the hosted workflow reads which reviewers it names.
    MARKER = '<!-- shaka:local-reviewers [^\n]* -->'
    # `>` as a JSON escape, which never ends an HTML comment.
    ESCAPED_GT = '\u003e'

    # What a closing line claims. `by` is the text between BY and EFFORT; `reviewer` is who it names,
    # or nil when that text names no reviewer.
    Reading = Data.define(:line, :head, :by, :reviewer, :effort, :findings)

    # The one comparison of two reviewers: CLI and model, folding case. A reviewer that names no model
    # is its own reviewer, not a wildcard. Lowercasing, unlike casecmp? or a case-insensitive regexp,
    # never matches one ligature against a different one.
    def self.same?(one, other) = key(one) == key(other)

    # What same? compares, for grouping reviewers.
    def self.key(reviewer) = [reviewer.cli.downcase, reviewer.model&.downcase]

    # Whether two recorded values, in any form stored accepts, name the same reviewer.
    def self.matches?(one, other)
      mine = stored(one)
      theirs = stored(other)
      !mine.nil? && !theirs.nil? && same?(mine, theirs)
    end

    # The folded CLI[/MODEL] spelling of a recorded value, for tallies and map keys; other text folds as written.
    def self.canonical(value) = stored(value)&.then { key(it).compact.join('/') } || value.to_s.downcase

    # How a recorded value reads in a message or a table: CLI[/MODEL], or the value as written.
    def self.label(value) = stored(value)&.to_s || value.to_s

    def self.read(text)
      found = text.to_s.match(LINE)
      found && Reading.new(line: found[0].strip, head: found[1], by: found[2], reviewer: named(found[2]),
                           effort: found[3], findings: found[4].to_i)
    end

    # A reading that names a reviewer, the only kind merge evidence counts.
    def self.read_identified(text)
      reading = read(text)
      reading if reading&.reviewer
    end

    # Whether text closes with the line for head and reviewer, given in any form stored reads. Reviewer case
    # folds because the settings spelling may differ from a value an agent passes; effort, when given, must
    # match exactly.
    def self.closes?(text, head:, reviewer:, effort: nil)
      reading = read(text) if text.valid_encoding?
      return false unless reading && reading.head == head && (effort.nil? || reading.effort == effort)

      expected = stored(reviewer)
      matches?(reading.reviewer, expected) && reading.reviewer.provider.casecmp?(expected.provider)
    end

    # The effort and count text a report ends with, as written, or nil.
    def self.closing(text) = text.match(CLOSING)&.captures

    def self.line(head:, reviewer:, effort:, findings:)
      "#{opening(head, reviewer)} EFFORT #{effort} FINDINGS #{findings}"
    end

    # The start of the line, for a refusal that names whose line is missing.
    def self.opening(head, reviewer)
      model = " MODEL #{reviewer.model}" if reviewer.model
      "REVIEWED #{head} BY #{reviewer.cli}#{model} PROVIDER #{reviewer.provider}"
    end

    # JSON readers decode the escaped `>`, so no value can close the HTML comment early.
    def self.marker(head, reviewers)
      json = JSON.generate('head' => head, 'reviewers' => reviewers.map(&:to_h)).gsub('>', ESCAPED_GT)
      "<!-- shaka:local-reviewers #{json} -->"
    end

    # The reviewer the text between BY and EFFORT names. Earlier releases wrote PROVIDER/FAMILY, which
    # reads as that family's CLI with no model.
    def self.named(by)
      labeled = by.match(LABELED)
      return Reviewer.new(cli: labeled[1], model: labeled[2], provider: labeled[3]) if labeled

      # Earlier releases stripped each part before checking it, so `OpenAI / Codex` counted.
      provider, family, extra = by.split('/', -1).map(&:strip)
      parts = [provider, family]
      return unless extra.nil? && parts.all? { it.is_a?(String) && it.match?(/\A[^[:space:]]+(?: [^[:space:]]+)*\z/) }

      Reviewer.new(cli: cli_for(provider, family), provider:)
    end

    private_class_method :named
  end
end
