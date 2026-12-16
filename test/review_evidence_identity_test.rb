# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'review_evidence_fixture'
require 'json'
require 'shaka/local_review'

# How test/fixtures/review_evidence.yml rows name reviewers: the line Shaka writes, the report check, and the marker.
class ReviewEvidenceIdentityTest < Minitest::Test
  include ReviewEvidenceFixture

  # An old line whose family is no CLI name still reads, but no reviewer Shaka writes now carries one.
  def test_the_module_writes_a_line_its_reader_reads_back
    ATTESTATIONS.select { written?(it) }.each do |row|
      reviewer = reviewer(row['identity'])
      line = Shaka::ReviewAttestation.line(head: HEAD, reviewer:, effort: 'high', findings: 2)
      assert_equal [line, HEAD, reviewer, 'high', 2], read_back(line), row['name']
    end
  end

  def test_a_report_check_matches_head_reviewer_and_effort
    ATTESTATIONS.select { it['identity'] }.each do |row|
      assert_equal [true, false, false], report_checks(row), row['name']
    end
  end

  def test_a_report_check_refuses_a_body_without_an_identified_reading
    ATTESTATIONS.reject { it['identity'] }.each do |row|
      refute closes?(row, head: HEAD, reviewer: reviewer('cli' => 'codex', 'provider' => 'openai')), row['name']
    end
  end

  # A line whose PROVIDER disagrees with the CLI's company names a different recipient than the run reached.
  def test_a_report_check_refuses_another_provider
    body = "REVIEWED #{HEAD} BY claude PROVIDER openai EFFORT high FINDINGS 0\n"

    refute Shaka::LocalReviewEvidence.valid?(body, head: HEAD, reviewer: 'claude')
  end

  # An unsupported old pair keeps its whole spelling, so no command-line value or launch names it.
  def test_an_unsupported_old_pair_names_no_supported_cli
    entry = { 'provider' => 'acme', 'model_family' => 'claude' }

    assert_equal 'acme/claude', Shaka::ReviewAttestation.reviewer(entry).cli
    assert_nil Shaka::ReviewAttestation.entry([entry], Shaka::ReviewAttestation.parse('claude'))
  end

  # A saved round from an unsupported old pair still reads, so republishing keeps its history.
  def test_a_stored_unsupported_old_pair_still_reads
    assert_equal({ 'cli' => 'acme/my-model', 'provider' => 'acme' }, Shaka::ReviewAttestation.stored('acme/my-model').to_h)
  end

  # A read that skips the schema may hold another entry's malformed model; the lookup passes over it.
  def test_an_entry_lookup_skips_a_malformed_model
    entries = [{ 'provider' => 'anthropic', 'model_family' => 'claude', 'model' => 3 },
               { 'provider' => 'openai', 'model_family' => 'codex' }]

    assert_equal entries.last, Shaka::ReviewAttestation.entry(entries, Shaka::ReviewAttestation.parse('codex'))
  end

  # A model holding `-->` cannot close the marker's HTML comment.
  def test_a_marker_never_closes_its_comment_early
    marker = Shaka::ReviewAttestation.marker(HEAD, [reviewer('cli' => 'claude', 'model' => 'x-->', 'provider' => 'a')])

    assert_equal 1, marker.scan('-->').size
    assert_equal 'x-->', JSON.parse(marker[/\{.*\}/])['reviewers'].first['model']
  end

  # String#casecmp? folds one ligature onto another; the report check never did.
  def test_a_report_check_keeps_ligatures_apart
    body = "REVIEWED #{HEAD} BY claude MODEL \u{FB03} PROVIDER anthropic EFFORT high FINDINGS 0\n"
    other = reviewer('cli' => 'claude', 'model' => "f\u{FB01}", 'provider' => 'anthropic')

    refute Shaka::LocalReviewEvidence.valid?(body, head: HEAD, reviewer: other)
  end

  # A reviewer that names no model is its own reviewer, not a wildcard for every model on its CLI.
  def test_a_reviewer_without_a_model_is_not_a_wildcard
    bare = reviewer('cli' => 'claude', 'provider' => 'anthropic')
    sonnet = bare.with(model: 'claude-sonnet-5-5')

    assert Shaka::ReviewAttestation.same?(bare, bare.with(cli: 'CLAUDE'))
    refute Shaka::ReviewAttestation.same?(bare, sonnet)
    refute Shaka::ReviewAttestation.same?(sonnet, bare)
    refute Shaka::ReviewAttestation.same?(sonnet, sonnet.with(model: 'claude-opus-5-5'))
  end

  # Command-line values split at the first `/`, so a CLI name must never hold one.
  def test_every_cli_name_is_a_plain_token
    Shaka::RepositoryConfig::ReviewerEntry::CLIS.each_key { assert_match(/\A[a-z0-9-]+\z/, it) }
  end

  def test_the_module_renders_each_marker
    MARKERS.select { it['reviewers'] }.each do |row|
      reviewers = row['reviewers'].map { reviewer(it) }
      assert_equal row['line'], Shaka::ReviewAttestation.marker(row['head'], reviewers), row['name']
    end
  end

  # The marker is plain JSON, so jq and JSON.parse read its fields by name.
  def test_each_rendered_marker_parses_as_json
    MARKERS.select { it['reviewers'] }.each do |row|
      expected = { 'head' => row['head'], 'reviewers' => row['reviewers'] }
      assert_equal expected, JSON.parse(row['line'][/\{.*\}/]), row['name']
    end
  end

  private

  def read_back(line)
    reading = Shaka::ReviewAttestation.read("Report.\n\n#{line}\n")
    reading.to_h.values_at(:line, :head, :reviewer, :effort, :findings)
  end

  # Matches with the reviewer's case swapped; refuses another effort's case or another head.
  def report_checks(row)
    head, effort = row['reading'].values_at('head', 'effort')
    reviewer = reviewer(row['identity'])
    swapped = reviewer.with(cli: reviewer.cli.swapcase, model: reviewer.model&.swapcase)
    [closes?(row, head:, reviewer: swapped, effort:), closes?(row, head:, reviewer:, effort: effort.swapcase),
     closes?(row, head: SHAS.values.find { it != head }, reviewer:)]
  end
end
