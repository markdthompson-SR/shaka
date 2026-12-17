# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'review_prompt_file_test'
require 'shaka/local_review'
require 'shaka/review_coverage'
require 'cgi'
require 'tempfile'

# Records the reply instead of posting it, and renders it as GitHub would for the parts publication checks:
# each table, each disclosure as written, and the closing line as the last paragraph.
class SameCliRenderingGitHub
  include Shaka::Publishing

  attr_reader :replies

  def initialize = @replies = []
  def number = 7
  def repository = 'o/r'
  def viewer_login = 'agent'
  def issue_comments = []
  def api(_path) = {}
  def api_list(_path) = []

  def markdown(body)
    *rest, last = body.rstrip.lines
    tables = '<table></table>' * body.lines.count { it.start_with?('| ---') }
    "#{tables}#{rest.join}<p>#{CGI.escapeHTML(last.strip)}</p>"
  end

  def reply(body:, key:, **)
    @replies << [key, body]
    { 'id' => 1 }
  end
end

# The record and publish steps a delivery takes after both reviews, run as the helper runs them.
module SameCliLedgerSteps
  private

  # Each reviewer's one finding is recorded under its own CLI/MODEL value.
  def record(ledger)
    Tempfile.create(['record-', '.json']) do |file|
      file.write(JSON.generate('findings' => findings))
      file.close
      _, error, status = Open3.capture3(*SHAKA_COMMAND, 'review', 'record', '--ledger', ledger, '--content-file',
                                        file.path)
      assert_predicate status, :success?, error
    end
  end

  def findings
    self.class::MODELS.each_with_index.map do |model, index|
      { 'id' => "F#{index + 1}", 'summary' => "Finding from #{model}", 'class' => 'nit',
        'disposition' => 'documented', 'reviewers' => { "claude/#{model}" => '1' } }
    end
  end

  def select_reviewers(root, base, bin)
    output, error, status = Open3.capture3({ 'PATH' => "#{bin}:#{ENV.fetch('PATH')}", 'HOME' => root },
                                           *ReviewPromptFileFixture::COMMAND, 'reviewer', '--root', root, '--ref', base,
                                           '--implementer', 'codex')
    assert_predicate status, :success?, error
    parsed = JSON.parse(output)
    refs = parsed.fetch('considered').to_h { [it.fetch('reviewer'), it['hint_ref']] }
    [parsed.fetch('reviewers'), refs]
  end

  def publish(ledger)
    github = SameCliRenderingGitHub.new
    _, error = capture_io { @status = Shaka::LocalReview.run(['publish', 'o/r', '7', '--content-file', ledger], github:) }
    assert_equal 0, @status, error
    github.replies.first.last
  end
end

# Two reviewers on one CLI with different models stay two reviewers from selection to the published count.
class SameCliReviewersTest < Minitest::Test
  include ReviewPromptFileFixture
  include SameCliLedgerSteps

  MODELS = %w[claude-sonnet-5-5 claude-opus-5-5].freeze
  HINTS = ['General changes', 'Review `Ruby` and <details> in app\tasks'].freeze
  AGENTS = MODELS.zip(HINTS).map do |model, hint|
    { 'cli' => 'claude', 'model' => model, 'hint' => hint }
  end.freeze
  REVIEW = { 'local_review_agents' => AGENTS, 'local_review_count' => 2 }.freeze

  def test_two_models_on_one_cli_select_run_record_publish_and_count_apart
    with_repository(REVIEW) do |*checkout|
      fake_claude(checkout.last)
      selected, hint_refs = select_reviewers(*checkout.values_at(0, 1, 3))
      assert_equal MODELS.map { "claude/#{it}" }, selected
      assert_match(%r{\Apublic:claude/#{Regexp.escape(MODELS.last)}:\h{32}\z}, hint_refs.fetch("claude/#{MODELS.last}"))

      review_each(checkout, selected, hint_refs) do |ledger|
        record(ledger)
        assert_published(ledger, checkout[2])
      end
    end
  end

  def test_wrong_reviewer_hint_ref_is_refused_before_launch
    with_repository(REVIEW) do |*checkout|
      fake_claude(checkout.last)
      _selected, hint_refs = select_reviewers(*checkout.values_at(0, 1, 3))
      output, _error, status = run_review(*checkout, '--reviewer', "claude/#{MODELS.last}",
                                          '--used-hint', hint_refs.fetch("claude/#{MODELS.first}"))
      refute_predicate status, :success?
      assert_equal 'setup_failure', JSON.parse(output).fetch('failure_stage')
      refute_path_exists File.join(checkout.first, 'trace.json')
    end
  end

  def test_a_value_without_a_model_is_its_own_reviewer
    with_repository(REVIEW) do |root, base, head, bin|
      fake_claude(bin)
      Dir.mktmpdir('shaka-same-cli-ledger') do |directory|
        output, error, status = run_review(root, base, head, bin, '--reviewer', 'claude', '--ledger',
                                           File.join(directory, 'ledger.json'))

        assert_predicate status, :success?, "#{output}\n#{error}"
        assert_equal({ 'cli' => 'claude', 'provider' => 'anthropic' }, JSON.parse(output).fetch('reviewer'))
        assert_nil trace(root).fetch('model')
      end
    end
  end

  def test_an_old_provider_and_family_value_points_to_the_cli
    with_repository(REVIEW) do |root, base, head, bin|
      output, = run_review(root, base, head, bin, '--reviewer', 'anthropic/claude')

      assert_includes JSON.parse(output).fetch('reason'), 'use claude or claude/MODEL instead of anthropic/claude'
    end
  end

  private

  # Runs each reviewer into one ledger, each launching the model its value names, and yields the ledger.
  def review_each(checkout, selected, hint_refs)
    Dir.mktmpdir('shaka-same-cli-ledger') do |directory|
      ledger = File.join(directory, 'ledger.json')
      assert_runs(selected.map { review(checkout, it, ledger, hint_refs) })
      assert_equal MODELS, @launched, 'each run launched the model its value names'
      yield ledger
    end
  end

  # CHECKOUT is the root, base, head, and CLI directory with_repository yields.
  def review(checkout, reviewer, ledger, hint_refs)
    flags = reviewer == "claude/#{MODELS.last}" ? ['--used-hint', hint_refs.fetch(reviewer)] : []
    output, error, status = run_review(*checkout, '--reviewer', reviewer, '--ledger', ledger, *flags)
    assert_predicate status, :success?, "#{output}\n#{error}"
    (@launched ||= []) << trace(checkout.first).fetch('model')
    File.unlink(File.join(checkout.first, 'trace.json'))
    JSON.parse(output)
  end

  # Each run launched its own model and closed with a line naming it; the ledger kept both rounds apart.
  def assert_runs(results)
    assert_equal(MODELS.map { { 'cli' => 'claude', 'model' => it, 'provider' => 'anthropic' } },
                 results.map { it.fetch('reviewer') })
    results.zip(MODELS).each do |result, model|
      assert_includes File.read(result.fetch('report')), "BY claude MODEL #{model} PROVIDER anthropic EFFORT"
    end
  end

  # The published comment names both reviewers in its marker, attributes each finding to its own reviewer, and
  # the count credits two reviewers.
  def assert_published(ledger, head)
    body = publish(ledger)
    assert_hint(body)
    reviewers = MODELS.map { { 'cli' => 'claude', 'model' => it, 'provider' => 'anthropic' } }
    assert_equal({ 'head' => head, 'reviewers' => reviewers },
                 JSON.parse(body[/<!-- shaka:local-reviewers (\{.*\}) -->/, 1]))
    MODELS.each { assert_includes body, "Finding from #{it} — documented nit · Reported by: claude/#{it} ·" }
    rounds = JSON.parse(File.read(ledger)).fetch('rounds')
    assert_nil Shaka::ReviewCoverage.shortfall(REVIEW, rounds.map { it.fetch('reviewer') })
  end

  def assert_hint(body)
    Shaka::RenderedProse.source_escapes!(body)
    assert_includes CGI.unescapeHTML(body), "Selection hint: <code>#{HINTS.last}</code>"
    refute_includes body, HINTS.first
  end

  def trace(root) = JSON.parse(File.read(File.join(root, 'trace.json')))

  # Answers with the closing line the prompt asks for and records the model it was launched with.
  def fake_claude(bin)
    write_executable(bin, 'claude', <<~RUBY)
      #!/usr/bin/env ruby
      require 'json'
      prompt = STDIN.read
      model = ARGV[ARGV.index('--model') + 1] if ARGV.include?('--model')
      File.write(ENV.fetch('REVIEW_TRACE'), JSON.generate({ model:, args: ARGV }))
      line = prompt[/^End with exactly:\n(.*)$/, 1].sub('<n>', '0')
      line = line.sub('FINDINGS 0', 'FINDINGS 1')
      puts JSON.generate({ is_error: false, result: "1. **nit** Rename it\n\#{line}" })
    RUBY
  end
end
