# frozen_string_literal: true

require_relative 'post_implementation_disposition_test'

# A ready checkpoint recommends Merge, so it needs to know whether the PR requires QA.
class CheckpointQaRecordTest < Minitest::Test
  include PostImplementationDispositionFixture

  def record(type)
    { 'ref' => 'refs/shaka/qa-required/1/decision', 'object' => { 'type' => type, 'sha' => 'b' * 40 } }
  end

  # Returns the refusal; the shared publish helper discards it.
  def publish_with(github, recommendation)
    with_result do |result, path|
      File.write(path, JSON.generate(result.merge('disposition' => disposition(recommendation))))
      arguments = ['publish', 'example/test', '1', '--content-file', path, '--squash-message', message_file(path)]
      return capture_io { @status = Shaka::PostImplementation.run(arguments, github:) }.last
    end
  end

  def github_with(records) = PostImplementationPublicationFixture::GitHub.new('a' * 40).tap { it.qa_records = records }

  def test_merge_is_refused_before_any_write_when_the_qa_record_is_invalid
    github = github_with([record('blob')])
    error = publish_with(github, 'Merge')

    assert_equal 1, @status
    assert_empty github.bodies
    assert_includes error, 'whether this PR requires QA. Cannot read the QA decision record'
  end

  def test_merge_is_refused_before_any_write_when_github_will_not_list_the_record
    github = github_with([])
    github.define_singleton_method(:api_list) do |path|
      raise Shaka::Error, 'HTTP 404' if path.include?('/matching-refs/')

      super(path)
    end
    publish_with(github, 'Merge')

    assert_equal 1, @status
    assert_empty github.bodies
  end

  # Finish withdraws an earlier Merge recommendation this way, so it has to work while the record is unreadable.
  def test_a_blocked_checkpoint_still_publishes_when_the_qa_record_is_invalid
    github = github_with([record('blob')])
    publish_with(github, 'Revise before merge')

    assert_equal 0, @status
    assert github.snapshot['isDraft']
  end

  # QA approval comes after the checkpoint in ordinary delivery, so a readable requirement does not refuse it.
  def test_merge_publishes_when_qa_is_required_or_was_never_recorded
    [[record('commit')], []].each do |records|
      github = github_with(records)
      publish_with(github, 'Merge')

      assert_equal 0, @status
      assert_equal 1, github.bodies.size
    end
  end
end
