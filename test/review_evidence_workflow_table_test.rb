# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'review_evidence_fixture'
require 'json'

# The packaged Claude workflow's depth and result steps read test/fixtures/review_evidence.yml as recorded.
class ReviewEvidenceWorkflowTableTest < Minitest::Test
  include ReviewEvidenceFixture

  STEPS = YAML.load_file(File.expand_path('../skills/shaka/config/claude-code-review.yml', __dir__))
              .dig('jobs', 'claude-review', 'steps')
  DEPTH = STEPS.find { it['id'] == 'depth' }.fetch('run')
  RESULT = STEPS.find { it.dig('env', 'EXECUTION_FILE') }.fetch('run')

  def setup
    @directory = Dir.mktmpdir('review-evidence')
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  def test_the_depth_step_reads_lines_and_markers
    ATTESTATIONS.each do |row|
      assert_equal row['depth'], short_pass?(review_comment(MARKERS.first['line'], row['body'])), row['name']
    end
    MARKERS.each { assert_equal it['claude'], short_pass?(review_comment(it['line'])), it['name'] }
  end

  def test_the_result_step_reads_hosted_reports
    ATTESTATIONS.each { assert_equal it['hosted'], hosted?(it['body']), it['name'] }
  end

  private

  def short_pass?(body)
    output_file = File.join(@directory, 'output')
    File.write(output_file, '')
    output, status = run_step(DEPTH, { 'user' => { 'login' => ACCOUNT }, 'html_url' => URL, 'body' => body },
                              'GITHUB_OUTPUT' => output_file, 'PR_AUTHOR' => ACCOUNT,
                              'LOCAL_REVIEW_WAIT_SECONDS' => '0', 'LOCAL_REVIEW_POLL_SECONDS' => '0')
    assert_predicate status, :success?, output
    File.read(output_file).include?("depth=shaka\n")
  end

  def hosted?(body)
    execution = File.join(@directory, 'execution.json')
    File.write(execution, JSON.generate([{ type: 'result', subtype: 'success', is_error: false, num_turns: 2 }]))
    _output, status = run_step(RESULT, { 'user' => { 'login' => 'claude[bot]' },
                                         'created_at' => '2026-09-30T00:01:00Z', 'body' => body },
                               'EXECUTION_FILE' => execution, 'REVIEW_OUTCOME' => 'success',
                               'REVIEW_STARTED_AT' => '2026-09-30T00:00:00Z')
    status.success?
  end

  # A fake gh serves the one comment; the step runs as the workflow runs it.
  def run_step(script, comment, environment)
    File.write(File.join(@directory, 'comments.json'), JSON.generate([[comment]]))
    File.write(File.join(@directory, 'gh'), "#!/bin/sh\ncat '#{@directory}/comments.json'\n")
    File.chmod(0o700, File.join(@directory, 'gh'))
    Open3.capture2e({ 'BASH_ENV' => nil, 'PATH' => "#{@directory}:#{ENV.fetch('PATH')}",
                      'GITHUB_REPOSITORY' => 'o/r', 'REVIEW_PR' => '1', 'REVIEW_HEAD' => HEAD,
                      'GITHUB_STEP_SUMMARY' => File.join(@directory, 'summary') }.merge(environment),
                    'bash', '-c', script)
  end
end
