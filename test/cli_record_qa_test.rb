# frozen_string_literal: true

require_relative 'cli_required_labels_fixture'

class CliRecordQaTest < Minitest::Test
  include CliRequiredLabelsFixture

  RECORD = <<~FAKE_GH
    if ARGV[0, 2] == %w[api repos/owner/repo/pulls/1]
      puts JSON.generate('state' => 'open', 'draft' => true, 'head' => { 'sha' => 'a' * 40 },
                         'base' => { 'sha' => 'b' * 40 }, 'body' => ENV['PR_BODY'])
      exit 0
    end
    if ARGV[0, 2] == %w[api repos/owner/repo/git/refs] && ARGV.include?('POST')
      if ENV['NO_CONTENTS_WRITE']
        warn 'gh: Contents write is required (HTTP 403)'
        exit 1
      end
      audit = ENV.fetch('QA_LATE_RECORD')
      abort 'record already submitted' if File.exist?(audit)
      File.write(audit, $stdin.read)
      puts '{}'
      exit 0
    end
  FAKE_GH

  def test_records_qa_on_a_draft_once_and_carries_it_to_merge
    with_gate(prefix: RECORD) do |root, ref, mutation|
      env = record_env(root)
      2.times { assert_recorded(root, env) }
      assert_equal({ 'ref' => 'refs/shaka/qa-required/1/decision', 'sha' => 'b' * 40 },
                   JSON.parse(File.read(env.fetch('QA_LATE_RECORD'))))

      _, error, status = run_merge(root, ref, mutation, *CONFIRMED, env:)
      refute_predicate status, :success?
      assert_includes error, 'qa-approved'
      refute_path_exists mutation
    end
  end

  def test_github_refuses_to_record_qa_without_contents_write
    with_gate(prefix: RECORD) do |root, _ref, _mutation|
      env = record_env(root).merge('NO_CONTENTS_WRITE' => '1')
      _, error, status = record(root, HEAD, env)

      refute_predicate status, :success?
      assert_includes error, 'Contents write access'
      refute_path_exists env.fetch('QA_LATE_RECORD')
    end
  end

  def test_a_moved_head_refuses_recording
    with_gate(prefix: RECORD) do |root, _ref, _mutation|
      env = record_env(root)
      _, error, status = record(root, 'd' * 40, env)

      refute_predicate status, :success?
      assert_includes error, 'head changed'
      refute_path_exists env.fetch('QA_LATE_RECORD')
    end
  end

  def test_recording_from_an_adopted_checkout_leaves_its_wrapper_unrun
    with_gate(prefix: RECORD) do |root, _ref, _mutation|
      env = record_env(root)
      marker = File.join(root, 'wrapper-ran')
      output, error, status = record(root, HEAD, env, candidate_marker: marker)

      refute_path_exists marker
      assert_predicate status, :success?, error
      assert_equal({ 'qaRequired' => true, 'head' => HEAD }, JSON.parse(output))
      assert_path_exists env.fetch('QA_LATE_RECORD')
    end
  end

  def test_recording_from_another_checkout_refuses_a_mismatched_root
    with_gate(prefix: RECORD) do |root, _ref, _mutation|
      marker = File.join(root, 'wrapper-ran')
      _, error, status = record(root, HEAD, record_env(root), candidate_marker: marker, chdir: Dir.pwd)

      refute_predicate status, :success?
      assert_includes error, 'target checkout'
      refute_path_exists marker
    end
  end

  private

  def record_env(root)
    qa_env(labels: '', required: false).merge('QA_LATE_RECORD' => File.join(root, 'recorded-qa'))
  end

  def record(root, head, env, candidate_marker: nil, chdir: root)
    Dir.mktmpdir('record-qa-tools') do |bin|
      candidate = File.join(root, 'fake-bin', 'gh')
      FileUtils.cp(candidate, File.join(bin, 'gh'), preserve: true)
      install_sentinel(candidate, candidate_marker) if candidate_marker
      path = [File.dirname(candidate), bin, ENV.fetch('PATH')].join(File::PATH_SEPARATOR)
      Open3.capture3(env.merge('PATH' => path), *COMMAND, 'record-qa', 'owner/repo', '1', '--root', root,
                     '--head', head, chdir:)
    end
  end

  def install_sentinel(command, marker)
    File.write(command, "#!/usr/bin/env ruby\nFile.write(#{marker.inspect}, 'ran')\nexit 29\n")
  end

  def assert_recorded(root, env)
    output, error, status = record(root, HEAD, env)

    assert_predicate status, :success?, error
    assert_equal({ 'qaRequired' => true, 'head' => HEAD }, JSON.parse(output))
  end
end
