# frozen_string_literal: true

require_relative 'local_review_commit_publish_test'
require_relative 'openrouter_fixture'
require 'shaka/local_review'

# Run the review CLI against the fixture transport.
module OpenrouterCommandFixture
  include OpenrouterFixture

  private

  def with_run(root, base, head, **choices)
    args = { root:, base:, head:, criteria_ref: base, reviewer: 'openrouter', model: MODEL, effort: 'high' }
    command = ['run', *review_arguments(args.merge(choices))]
    with_key do
      output, error = capture_io { @status = Shaka::LocalReview.run(command) }
      assert_empty error
      result = JSON.parse(output)
      yield result, @status
    ensure
      %w[report usage].each { |key| FileUtils.rm_f(result[key]) if result && result[key] }
    end
  end

  def review_arguments(args)
    args.compact.flat_map { |key, value| ["--#{key.to_s.tr('_', '-')}", value] }
  end
end

class OpenrouterRunnerTest < Minitest::Test
  include OpenrouterCommandFixture

  def test_runs_the_review_command_and_records_publishable_diff_only_evidence
    with_review_repository do |root, base, head|
      response = completion(head)
      with_request(capturing_request(response)) do
        with_run(root, base, head) do |result, status|
          assert_completed(result, status)
          assert_publishable(result)
        end
      end
    end
  end

  def test_wrong_head_attestation_fails_but_keeps_charged_usage
    with_review_repository do |root, base, head|
      with_request(->(*) { completion }) do
        with_run(root, base, head) do |result, status|
          assert_equal 1, status
          assert_equal 'report_validation', result.fetch('failure_stage')
          assert File.size?(result.fetch('usage'))
        end
      end
    end
  end

  def test_default_timeout_reaches_the_api_for_normalized_reviewer_identity
    assert_request_timeout(600, reviewer: 'OpenRouter')
  end

  def test_explicit_timeout_overrides_the_deepseek_default
    assert_request_timeout(90, timeout_seconds: '90')
  end

  def test_unsupported_model_or_effort_fails_before_a_request
    [{ model: 'deepseek-flash' }, { model: nil }, { effort: 'medium' }].each do |choices|
      with_review_repository do |root, base, head|
        with_request(->(*) { flunk 'unsupported settings must not reach the API' }) do
          with_run(root, base, head, **choices) do |result, status|
            assert_setup_failure(result, status)
          end
        end
      end
    end
  end

  private

  def assert_request_timeout(expected, **choices)
    with_review_repository do |root, base, head|
      with_request(->(_data, **options) { completion(head).tap { assert_equal expected, options.fetch(:timeout) } }) do
        with_run(root, base, head, **choices) do |result, status|
          assert_equal 0, status
          assert_equal 'completed', result.fetch('status')
        end
      end
    end
  end

  def capturing_request(response)
    lambda do |prompt, **|
      @prompt = prompt
      response
    end
  end

  def assert_completed(result, status)
    assert_equal 0, status
    assert_equal 'completed', result.fetch('status')
    assert_includes result.fetch('coverage'), 'Supplied diff only'
    assert_includes @prompt, 'puts :after'
    assert_includes @prompt, 'API has no filesystem or tools'
  end

  def assert_setup_failure(result, status)
    assert_equal 1, status
    assert_equal 'setup_failure', result.fetch('failure_stage')
    refute result.fetch('attempted')
  end

  def assert_publishable(result)
    round = result.merge('effort' => 'high')
    body = Shaka::LocalReviewLoopComment.new({ 'rounds' => [round] }, subject: ->(*) { 'fixture' }).render
    assert_includes body, MODEL
    assert_includes body, 'Supplied diff only'
    assert_equal "REVIEWED #{result.fetch('head')} BY deepseek/openrouter EFFORT high FINDINGS 0", body.lines.last.strip
  end
end

class OpenrouterStartTest < Minitest::Test
  include OpenrouterCommandFixture

  def test_publication_counts_confirmed_api_errors_but_not_timeouts
    with_review_repository do |root, base, head|
      Dir.mktmpdir do |directory|
        ledger = File.join(directory, 'review.json')
        check_api_failures(root, base, head, ledger:)
        publish_completion(root, base, head, ledger:)
      end
    end
  end

  def test_empty_choice_does_not_confirm_a_start
    with_review_repository do |root, base, head|
      Dir.mktmpdir do |directory|
        ledger = File.join(directory, 'review.json')
        run_attempt(root, base, head, ledger:, stage: 'report_validation') { { 'choices' => [{}] } }
        publish_completion(root, base, head, ledger:, starts: 1)
      end
    end
  end

  def test_cleanup_failure_after_persistence_does_not_double_count
    with_review_repository do |root, base, head|
      Dir.mktmpdir do |directory|
        ledger = File.join(directory, 'review.json')
        with_request(->(*) { completion(head) }) do
          replacing_method(File, :rename, fail_cleanup_once(ledger)) do
            assert_cleanup_failure(root, base, head, ledger:)
          end
        end
      end
    end
  end

  private

  def check_api_failures(root, base, head, ledger:)
    run_attempt(root, base, head, ledger:) { raise Timeout::Error }
    run_attempt(root, base, head, ledger:) { api_error(0) }
    attempts = File.readlines("#{ledger}.attempts.jsonl")
    assert(attempts.none? { |line| JSON.parse(line)['reviewer_started'] })
    run_attempt(root, base, head, ledger:) { api_error(20) }
    refute_includes File.read("#{ledger}.attempts.jsonl"), 'private-detail'
  end

  def api_error(tokens)
    { 'usage' => { 'completion_tokens' => tokens }, 'error' => { 'message' => 'private-detail' } }
  end

  def fail_cleanup_once(ledger)
    rename = File.method(:rename)
    failed = false
    lambda do |source, destination|
      if !failed && File.identical?(destination, ledger) && !JSON.parse(File.read(source)).key?('running')
        failed = true
        raise Errno::EIO, 'cleanup interrupted'
      end
      rename.call(source, destination)
    end
  end

  def assert_cleanup_failure(root, base, head, ledger:)
    with_run(root, base, head, ledger:) do |result, status|
      assert_equal 1, status
      assert_includes result.fetch('reason'), 'cleanup interrupted'
      assert_starts(ledger, 1)
    end
  end

  def publish_completion(root, base, head, ledger:, starts: 2)
    with_request(->(*) { completion(head) }) do
      with_run(root, base, head, ledger:) do |_, status|
        assert_equal 0, status
        assert_starts(ledger, starts)
      end
    end
  end

  def run_attempt(root, base, head, ledger:, stage: 'cli_failure', &response)
    with_request(response) do
      with_run(root, base, head, ledger:) do |result, status|
        assert_equal 1, status
        assert_equal stage, result.fetch('failure_stage')
      end
    end
  end

  def assert_starts(ledger, starts)
    github = LocalReviewCommitPublishTest::Timeline.new
    _, errors = capture_io { @status = Shaka::LocalReview.run(['publish', 'o/r', '7', '--content-file', ledger], github:) }
    assert_equal 0, @status, errors
    assert_includes github.replies.last.last, "**Reviewer starts:** at least #{starts} (1 completed)"
  end
end
