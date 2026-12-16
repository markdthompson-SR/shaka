# frozen_string_literal: true

require_relative 'test_helper'
require 'shaka/publication/agent_time'
require 'shaka/publication/timeline_steps'

# In the description only the generated Timings section's first record counts, so a quoted example never becomes
# saved history.
class CarriedTimingsTest < Minitest::Test
  LINKED = "<!-- shaka:estimated-cost -->\n<details>\n<summary>Timings · in the timings comment</summary>\n\n" \
           "<!-- shaka:stats {} -->\nRECORD\n</details>\n\n<details>\n<summary>Notes</summary>\n\nEXAMPLE\n</details>"

  def test_an_example_quoted_after_the_record_is_not_carried
    assert_equal ['a' * 16], ids(region("#{hidden('a')}\n```\n#{hidden('b')}\n```"))
  end

  # A linked description has no record of its own, so an example quoted in another section is still not one.
  def test_only_the_generated_timings_section_of_a_description_is_read
    example = "```\n#{hidden('b')}\n```"

    assert_empty ids(region(LINKED.sub('RECORD', 'Read every timing.').sub('EXAMPLE', example)))
    assert_equal ['a' * 16], ids(region(LINKED.sub('RECORD', hidden('a')).sub('EXAMPLE', example)))
  end

  # Working time can stay the same while waiting or a tool's time grows, so the copy with the larger totals wins.
  def test_a_session_whose_waiting_or_tool_time_grew_keeps_its_newer_totals
    [{ 'waiting_ms' => 60_000 }, { 'tools' => { 'files' => 60_000 } }].each do |grown|
      inline = session.merge(grown)
      pull = { 'body' => region(Shaka::AgentTime.hidden([inline])), 'shaka_timings_comment' => Shaka::AgentTime.hidden([session]),
               'head' => { 'repo' => { 'full_name' => 'o/r' } }, 'base' => { 'repo' => { 'full_name' => 'o/r' } } }
      assert_equal [inline], Shaka::AgentTime.attach({}, pull)['agent_time']
    end
  end

  private

  def session
    { 'id' => 'a' * 16, 'host' => 'Codex', 'active_ms' => 1000, 'model_ms' => 500, 'waiting_ms' => 0,
      'between_turns_ms' => 0, 'tools' => {} }
  end

  def hidden(letter)
    Shaka::TimelineSteps.hidden([{ 'id' => letter * 16, 'command' => 'evidence run', 'check' => 'validate',
                                   'at' => '2026-10-18T08:05:00Z', 'duration_ms' => 60_000, 'exit' => 0 }])
  end

  def region(text) = "<!-- shaka:begin -->\n#{text}\n<!-- shaka:end -->"

  def ids(body) = Shaka::TimelineSteps.read(body).first.map { it['id'] }
end
