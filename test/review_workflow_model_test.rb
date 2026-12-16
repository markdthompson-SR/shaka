# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'yaml'
require_relative 'review_workflow_helper'

# The result step names the model that ran, from the execution file.
class ReviewWorkflowModelTest < Minitest::Test
  include ReviewWorkflowHelper

  def setup
    @directory = Dir.mktmpdir('review-model')
    @summary = File.join(@directory, 'summary.md')
    @execution = File.join(@directory, 'execution.json')
    workflow = YAML.load_file(File.expand_path('../.github/workflows/claude-code-review.yml', __dir__))
    @script = workflow.dig('jobs', 'claude-review', 'steps').find { it.dig('env', 'EXECUTION_FILE') }.fetch('run')
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  # modelUsage is the only evidence of the model that ran; the report line is Claude's own claim.
  def test_the_summary_names_each_observed_model
    observed = result.merge(modelUsage: { 'claude-sonnet-5-5' => { inputTokens: 1 }, 'bad <b>' => {},
                                          'claude-opus-5[1m]' => {} })
    output, status, summary = run_result([observed], comments: [report])

    assert_predicate status, :success?, output
    assert_includes summary, 'Observed model: bad??b?, claude-opus-5[1m], claude-sonnet-5-5'
  end

  def test_a_failed_run_still_names_the_observed_model
    observed = result.merge(is_error: true, modelUsage: { 'claude-sonnet-5-5' => {} })
    _output, status, summary = run_result([observed], outcome: 'failure')

    refute_predicate status, :success?
    assert_includes summary, 'Observed model: claude-sonnet-5-5'
  end

  def test_an_execution_without_model_usage_says_so
    _output, _status, summary = run_result([result], comments: [report])

    assert_includes summary, 'Observed model: UNKNOWN'
  end
end
