# frozen_string_literal: true

require_relative 'stalls_helper'

# A description the check cannot read as exactly one WIP note neither posts nor clears an alert.
class StallsNotesTest < Minitest::Test
  include StallsHelper

  # Two notes can disagree, however the second is titled, even when the first lost its closing.
  def test_two_wip_notes_leave_an_earlier_alert_untouched
    headings = ['<summary>WIP Details</summary>', '<summary>wip  Details </summary>',
                '<summary><b>WIP</b>&nbsp;Details</summary>', "<summary>WIP\nDetails</summary >",
                '<summary>WIP&#160;Details</summary>', "<summary>&#87;IP\u2002De\u200Btails</summary>",
                '<summary>WIP De<b>tail</b>s</summary>', '<summary>WIP&ensp;Details</summary>',
                '<summary>W&shy;IP De&ZeroWidthSpace;tails</summary>']
    bodies = headings.map { second_note(it) }
    unclosed = second_note(headings.first, unclosed: true)

    assert_empty posts([*bodies, unclosed].map { pull(body: it, comments: marker) })
  end

  # The reader takes the first stop row, so a row or table added after the fields, however written, makes the
  # note unreadable.
  def test_a_second_stop_row_leaves_an_earlier_alert_untouched
    note = HandoffFixtures.description(RUNNING)
    second_table = "\n| Field | Value |\n| --- | --- |\n| Stopped because | paused |"
    rows = ['| Stopped because | paused |', '|Stopped because|paused|', '  | Stopped because | paused |',
            'Stopped because | paused', second_table]
    extra_rows = rows.map do |row|
      note.sub(/^\| Next action \|.*\n/) { "#{it}#{row}\n" }
    end

    assert_empty posts(extra_rows.map { pull(body: it, comments: marker) })
  end

  # A section that only mentions WIP is not a second note.
  def test_a_summary_mentioning_wip_is_not_a_second_note
    bodies = ['WIP label history', 'Swipe details'].map do |title|
      section = "<details>\n<summary>#{title}</summary>\n\nNotes.\n</details>\n<!-- shaka:end -->"
      HandoffFixtures.description(RUNNING).sub('<!-- shaka:end -->', section)
    end

    assert_equal [1528, 1528], numbers(scan(bodies.map { pull(body: it) }))
  end

  # A stop row in another table, such as the evidence table, is not part of the note.
  def test_a_stop_row_outside_the_note_does_not_hide_it
    table = "| Stopped because | Expected result |\n| --- | --- |\n| paused | skipped |"
    body = HandoffFixtures.description(RUNNING).sub('## Verification', "## Verification\n\n#{table}")

    assert_equal [1528], numbers(scan([pull(body:)]))
  end

  private

  # The running note, then a paused one under the summary line `heading`. An unclosed first note reads as one
  # note through both.
  def second_note(heading, unclosed: false)
    paused = HandoffFixtures.description(RUNNING.merge('stopped_because' => 'paused'))
    second = paused[%r{<details>\n<summary>WIP Details.*?</details>}m].sub('<summary>WIP Details</summary>') { heading }
    first = HandoffFixtures.description(RUNNING)
    first = first.gsub("\n\n</details>", "\n</details>") if unclosed
    first.sub('<!-- shaka:end -->', "#{second}\n<!-- shaka:end -->")
  end
end
