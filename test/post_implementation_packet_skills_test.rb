# frozen_string_literal: true

require_relative 'support/post_implementation_fixture'

# The checkpoint packet carries skills_used and enforces its description schema and packet cap.
class PostImplementationPacketSkillsTest < Minitest::Test
  include PostImplementationFixture

  def skill(**changes)
    { 'name' => 'shaka', 'source' => 'ShakaCode/shaka', 'revision' => '785a02f55c9a',
      'phase' => 'implementation', 'contribution' => 'Delivery workflow',
      'evidence' => 'agent-reported', 'corroboration' => nil }.merge(changes)
  end

  def reviewer_packet(root)
    JSON.parse(checkpoint_trace(root).fetch('prompt')[/--- BEGIN PACKET DATA \h+ ---\n(.*?)\n--- END PACKET DATA/m, 1])
  end

  def assert_refused_before_invocation(packet)
    @packet = packet
    with_repository do |root, base, head, bin|
      fake_checkpoint(bin, head)
      result, status = run_checkpoint(root, base, head, bin)

      refute_predicate status, :success?
      assert_equal 'setup_failure', result.fetch('failure_stage'), result.inspect
      refute_path_exists File.join(root, 'trace.json')
    end
  end

  def test_skills_used_reaches_the_reviewer
    skills = [skill, skill('name' => 'writing-for-agents', 'source' => 'mattpocock/skills', 'revision' => 'UNKNOWN',
                           'contribution' => 'Structured the checkpoint prompt',
                           'evidence' => 'corroborated', 'corroboration' => 'Read SKILL.md before editing')]
    @packet = CHECKPOINT_CONTENT.merge('skills_used' => skills)
    with_repository do |root, base, head, bin|
      fake_checkpoint(bin, head)
      result, status = run_checkpoint(root, base, head, bin)

      assert_predicate status, :success?, result.inspect
      assert_equal skills, reviewer_packet(root)['skills_used']
    end
  end

  def test_missing_skills_used_yields_an_empty_list
    @packet = CHECKPOINT_CONTENT.except('skills_used')
    with_repository do |root, base, head, bin|
      fake_checkpoint(bin, head)
      result, status = run_checkpoint(root, base, head, bin)

      assert_predicate status, :success?, result.inspect
      assert_equal [], reviewer_packet(root)['skills_used']
    end
  end

  def test_malformed_or_oversized_skills_used_stops_before_invocation
    [CHECKPOINT_CONTENT.merge('skills_used' => 'shaka'),
     CHECKPOINT_CONTENT.merge('skills_used' => [{ 'name' => 'shaka' }]),
     CHECKPOINT_CONTENT.merge('skills_used' => [skill('contribution' => 'x' * 150_000)])].each do |packet|
      assert_refused_before_invocation(packet)
    end
  end
end
