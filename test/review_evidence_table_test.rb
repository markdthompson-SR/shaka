# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'review_evidence_fixture'
require 'shaka/local_review'
require 'shaka/merge_review_evidence'
require 'shaka/review_reply'

# Every Ruby reader of review evidence agrees with test/fixtures/review_evidence.yml.
class ReviewEvidenceTableTest < Minitest::Test
  include ReviewEvidenceFixture

  GitHub = Struct.new(:issue_comments) do
    def viewer_login = ACCOUNT
  end

  def test_the_module_reads_each_line
    ATTESTATIONS.each do |row|
      reading = Shaka::ReviewAttestation.read(row['body'])
      assert_equal [row['reading'], row['identity']], columns(reading), row['name']
      assert_equal row['identity'] != false, !Shaka::ReviewAttestation.read_identified(row['body']).nil?, row['name']
    end
  end

  def test_merge_evidence_accepts_only_identified_readings
    ATTESTATIONS.each do |row|
      expected = if row['identity']
                   { 'reviewed' => row['reading']['head'], 'reviewer' => row['identity'],
                     'effort' => row['reading']['effort'], 'findings' => row['reading']['findings'] }
                 else
                   :missing
                 end
      assert_equal expected, merge_evidence(row), row['name']
    end
  end

  def test_review_history_owns_only_identified_readings
    history = Shaka::LocalReviewHistory.new(GitHub.new([]))
    ATTESTATIONS.each do |row|
      assert_equal row['identity'] != false, !history.send(:attestation, row['body']).nil?, row['name']
    end
  end

  def test_a_reply_names_the_reviewer_only_from_an_identified_reading
    ATTESTATIONS.each do |row|
      line = Shaka::ReviewReply::Evidence.line(body: row['body'], url: URL)
      next assert(line.start_with?('Responded to'), row['name']) unless row['identity']

      head, effort = row['reading'].values_at('head', 'effort')
      provider, model = row['identity'].values_at('provider', 'model')
      assert_includes line, "by #{provider}/#{model || 'UNKNOWN'} (#{effort}) on `#{head[0, 7]}`", row['name']
    end
  end

  def test_the_ledger_and_comment_read_the_closing_count
    ATTESTATIONS.each do |row|
      effort, findings = Shaka::ReviewAttestation.closing(row['body'])
      assert_equal [closing_text(row)], [effort && { 'effort' => effort, 'findings' => findings }], row['name']
    end
  end

  def test_a_review_header_holds_any_marker
    MARKERS.each do |row|
      count = Shaka::LocalReviewEvidence.pending_count(review_comment(row['line']))
      assert_equal row['header'], !count.nil?, row['name']
    end
  end

  # A reader with its own pattern drifts from the table; PR #1528 repaired the same drift eight times.
  def test_only_the_module_spells_the_line_or_marker
    lib = File.expand_path('../skills/shaka/lib', __dir__)
    spelled = Dir.glob('**/*.rb', base: lib).reject { it == 'shaka/review_attestation.rb' }.flat_map do |path|
      File.readlines(File.join(lib, path)).each_with_index.filter_map do |text, index|
        "#{path}:#{index + 1}" if !text.match?(/\A\s*#/) &&
                                  text.match?(/REVIEWED|shaka:local-reviewers|EFFORT.{0,40}FINDINGS/)
      end
    end

    assert_empty spelled, 'Read and write review attestations through Shaka::ReviewAttestation.'
  end

  private

  # A reading as the table records it: its text columns, then the reviewer it names or false.
  def columns(reading)
    return [nil, false] unless reading

    [reading.to_h.except(:line, :reviewer).transform_keys(&:to_s), reading.reviewer&.to_h || false]
  end

  def merge_evidence(row)
    comment = { 'user' => { 'login' => ACCOUNT }, 'html_url' => URL, 'body' => row['body'] }
    found = Shaka::MergeReviewEvidence.new(GitHub.new([comment])).call(row.dig('reading', 'head') || HEAD)
    found.slice('reviewed', 'reviewer', 'effort', 'findings')
  rescue Shaka::MergeReviewEvidence::Missing
    :missing
  end
end
