# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'review_evidence_fixture'
require 'tempfile'
require 'shaka/local_review'
require 'shaka/review_coverage'
require 'json'

# A published review round reads its report's closing line as test/fixtures/review_evidence.yml records.
class ReviewEvidenceCommentTableTest < Minitest::Test
  include ReviewEvidenceFixture

  # The comment keeps the count as written and closes with the reviewer's own line.
  def test_a_published_round_shows_the_count_and_line_as_written
    ATTESTATIONS.select { written?(it) }.each do |row|
      body = published_round(row['body'])
      assert_includes body, "· #{count_text(row)}</summary>", row['name']
      assert body.rstrip.end_with?("\n#{row['body'].strip}".lines.last), row['name']
    end
  end

  def test_a_round_refuses_a_report_without_a_reading
    ATTESTATIONS.reject { it['reading'] }.each do |row|
      assert_raises(Shaka::Error, row['name']) { published_round(row['body']) }
    end
  end

  # An old round and a new one on one commit publish together, name both in the marker, and both count.
  def test_a_mixed_pull_request_names_and_counts_both_reviewers
    MIXED.each do |row|
      Dir.mktmpdir('review-evidence-mixed') do |directory|
        rounds = row['rounds'].each_with_index.map { |round, index| mixed_round(round, directory, index) }
        assert_equal({ 'head' => HEAD, 'reviewers' => row['reviewers'] }, marker(rounds), row['name'])
        assert_nil shortfall(row['completed'], rounds), row['name']
      end
    end
  end

  private

  def shortfall(count, rounds)
    Shaka::ReviewCoverage.shortfall({ 'local_review_count' => count },
                                    rounds.map { it['reviewer'] })
  end

  def marker(rounds)
    body = Shaka::LocalReviewLoopComment.new({ 'rounds' => rounds }, subject: ->(_) { 'Subject' }).render
    JSON.parse(body[/<!-- shaka:local-reviewers (\{.*\}) -->/, 1])
  end

  def mixed_round(round, directory, index)
    path = File.join(directory, "report-#{index}.md")
    File.write(path, ReviewEvidenceFixture.expand(round['body']))
    { 'head' => HEAD, 'report' => path, 'reviewer' => round['reviewer'], 'findings' => [] }
  end

  def count_text(row)
    count = closing_text(row).fetch('findings')
    "#{count} #{count == '1' ? 'finding' : 'findings'}"
  end

  def nits(count)
    Array.new(count) do |index|
      { 'id' => "F#{index + 1}", 'summary' => 'Missing test', 'class' => 'nit', 'disposition' => 'documented' }
    end
  end

  # One round whose report is text, with a documented nit for each finding it counts.
  def published_round(text)
    reading = Shaka::ReviewAttestation.read(text)
    Tempfile.create(['report-', '.md']) do |file|
      file.write(text)
      file.close
      Shaka::LocalReviewComment.render('rounds' => [{ 'head' => reading&.head || HEAD, 'report' => file.path,
                                                      'reviewer' => reading&.reviewer || 'openai/codex',
                                                      'findings' => nits(reading&.findings || 0) }])
    end
  end
end
