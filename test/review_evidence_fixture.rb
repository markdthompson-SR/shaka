# frozen_string_literal: true

require 'yaml'

# Rows of test/fixtures/review_evidence.yml with HEAD and OTHER replaced by full commit SHAs.
module ReviewEvidenceFixture
  SHAS = { 'HEAD' => 'a' * 40, 'OTHER' => 'b' * 40 }.freeze
  HEAD = SHAS.fetch('HEAD')
  ACCOUNT = 'author'
  URL = 'https://github.com/o/r/pull/1#issuecomment-1'

  def self.expand(value) = value.is_a?(String) ? value.gsub(/\b(?:HEAD|OTHER)\b/, SHAS) : value

  def self.rows(name)
    YAML.load_file(File.join(__dir__, 'fixtures/review_evidence.yml')).fetch(name).map do |row|
      row.to_h do |key, value|
        [key, value.is_a?(Hash) ? value.transform_values { expand(it) } : expand(value)]
      end
    end
  end

  ATTESTATIONS = rows('attestations').freeze
  MARKERS = rows('markers').freeze
  MIXED = YAML.load_file(File.join(__dir__, 'fixtures/review_evidence.yml')).fetch('mixed').freeze

  # Whether a row names a reviewer Shaka could write today; an old family with a space still reads but never writes.
  def written?(row) = row['identity'] && row['identity']['cli'].match?(/\A[A-Za-z0-9-]+\z/)

  def reviewer(fields) = Shaka::ReviewAttestation::Reviewer.new(**fields.transform_keys(&:to_sym))

  def closes?(row, **) = Shaka::LocalReviewEvidence.valid?(row['body'], **)

  # The effort and count text the ledger and comment read from a row's body, or nil.
  def closing_text(row)
    reading = row['reading']
    row['closing'] || (reading && { 'effort' => reading['effort'], 'findings' => reading['findings'].to_s })
  end

  # A published local review comment, as Shaka writes it, holding this marker and closing line.
  def review_comment(marker, attestation = "REVIEWED #{HEAD} BY openai/codex EFFORT medium FINDINGS 1\n")
    "<!-- shaka:reply:local-review-loop-b45c4a9e2c80-77e4a72e9aa7 -->\n# Local Adversarial Review\n\n" \
      "#{marker}\n\n**Reviewed revision:** x\n\n**Outcome:** 1 finding needs attention\n\n#{attestation}"
  end
end
