# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'shaka/pr_record_report'

# Descriptions as the helper published them, and a report run over them without GitHub.
module PrRecordReportFixtures
  CLAIM = 'No real release was published; 1.0.0 will be the first.'

  private

  def only_record(body)
    JSON.parse(run_report([pull(1, body)], '--format', 'json'))['records'].first
  end

  # The Intent and Verification sections the helper publishes, inside its region of the description.
  def published(not_verified:, summary: '')
    content = { 'intent' => INTENT, 'verification' => VERIFICATION.merge('not_verified' => not_verified) }
    "<!-- shaka:begin -->\n#{summary}#{Shaka::IntentVerification.render(content).join("\n\n")}\n<!-- shaka:end -->"
  end

  def pull(number, body, merged = '2026-11-03T12:00:00Z')
    { 'number' => number, 'url' => "https://github.com/shakacode/shaka/pull/#{number}", 'mergedAt' => merged,
      'createdAt' => '2026-11-03T11:00:00Z', 'isCrossRepository' => false, 'body' => body }
  end

  def run_report(pulls, *extra)
    output, = capture_io do
      arguments = ['report', '--repository', 'shakacode/shaka', '--since', '2026-11-01', *extra]
      assert_equal 0, Shaka::PrRecordReport.run(arguments, fetch: ->(_options) { pulls })
    end
    output
  end
end

# https://github.com/shakacode/shaka/issues/1491: nothing gathered merged pull requests' Not verified lines,
# so a claim such as an untried first release was rediscovered by rereading descriptions one at a time.
# Each layout the helper has published reads back to the claim it carried.
class PrRecordReportLayoutTest < Minitest::Test
  include PrRecordReportFixtures

  def test_a_published_claim_is_read_back_from_the_rendered_description
    assert_equal ['claim', [CLAIM]], only_record(published(not_verified: CLAIM)).values_at('status', 'not_verified')
  end

  # Since #810 a pull request that proved everything publishes no line at all.
  def test_a_pull_request_that_proved_every_claim_carries_no_claim
    body = published(not_verified: 'Nothing.')

    refute_includes body, '**Not verified:**'
    assert_equal(['proved', nil], only_record(body).values_at('status', 'not_verified'))
  end

  # Between #553 and #810 the line was always published, even to say nothing went unproven.
  def test_the_earlier_layout_that_published_nothing_carries_no_claim
    body = "<!-- shaka:begin -->\n## Verification\n\n- Ran `bin/validate`.\n\n**Not verified:** Nothing.\n" \
           '<!-- shaka:end -->'

    assert_equal 'proved', only_record(body)['status']
  end

  # From late October to early November the line sat inside the Evidence and limitations fold, which followed
  # any custom sections.
  def test_the_folded_layout_reads_its_claim_past_a_custom_section
    fold = "<details>\n<summary>Evidence and limitations</summary>\n\n- Ran it.\n\n**Not verified:** #{CLAIM}\n\n" \
           '</details>'
    direct = "<!-- shaka:begin -->\n## Verification\n\nValidated.\n\n#{fold}\n<!-- shaka:end -->"

    sectioned = direct.sub("Validated.\n\n", "Validated.\n\n## Detail\n\nMore.\n\n")

    assert_equal [CLAIM], only_record(direct)['not_verified']
    assert_equal [CLAIM], only_record(sectioned)['not_verified']
  end

  # In that layout merge limitations showed above the fold under the same label; a reader saw both lines.
  def test_every_line_published_under_the_label_is_kept
    body = "<!-- shaka:begin -->\n## Verification\n\n**Not verified:** A merge limitation.\n\n<details>\n" \
           "<summary>Evidence and limitations</summary>\n\n- Ran it.\n\n**Not verified:** #{CLAIM}\n\n</details>\n" \
           '<!-- shaka:end -->'

    assert_equal ['A merge limitation.', CLAIM], only_record(body)['not_verified']
    assert_includes run_report([pull(1, body)]), "merged 2026-11-03\n  - A merge limitation.\n  - #{CLAIM}"
  end

  # Saving in GitHub's editor can leave CRLF endings, which would hide the archive guard's markers.
  def test_crlf_line_endings_still_read
    body = Shaka::Publishing.with_archive_guard(published(not_verified: CLAIM)).gsub("\n", "\r\n")

    assert_equal [CLAIM], only_record(body)['not_verified']
  end

  def test_a_comment_opener_inside_a_claim_is_text
    claim = '`<!--` handling was not verified.'

    assert_equal [claim], only_record(published(not_verified: claim))['not_verified']
  end

  def test_a_description_without_a_verification_section_is_unknown
    before_sections = "<!-- shaka:begin -->\n## Checkpoint\n\nReady.\n<!-- shaka:end -->"
    by_hand = "## Verification\n\n**Not verified:** Written by a person, outside the helper's region."

    assert_equal 'UNKNOWN', only_record(before_sections)['status']
    assert_equal 'UNKNOWN', only_record(by_hand)['status']
  end

  # Shaka writes UNKNOWN for a value it lacks, so a published claim may read UNKNOWN; it is still a claim.
  def test_a_claim_that_reads_unknown_stays_a_claim
    record = only_record(published(not_verified: 'UNKNOWN'))

    assert_equal(['claim', ['UNKNOWN']], record.values_at('status', 'not_verified'))
  end

  # Indented or tab-separated headings still open Verification and subsequent custom sections.
  def test_indented_and_tab_separated_verification_headings_read_their_claims
    ['   ## Verification', "##\tVerification"].each do |heading|
      body = "<!-- shaka:begin -->\n#{heading}\n\n**Not verified:** #{CLAIM}\n<!-- shaka:end -->"

      assert_equal(['claim', [CLAIM]], only_record(body).values_at('status', 'not_verified'))
    end
  end

  def test_indented_and_tab_separated_custom_sections_end_verification
    ['  ## Detail', "##\tDetail"].each do |heading|
      body = published(not_verified: 'Nothing.').sub(
        '<!-- shaka:end -->', "#{heading}\n\n**Not verified:** Not a claim.\n<!-- shaka:end -->"
      )

      assert_equal 'proved', only_record(body)['status']
    end
  end
end

# Text the author wrote inside the helper's region never stands in for the helper's own line.
class PrRecordReportAuthorTextTest < Minitest::Test
  include PrRecordReportFixtures

  EXAMPLE = "## Verification\n\n**Not verified:** Example only.\n"
  LIST_EXAMPLES = [
    "- ```markdown\n  ## Verification\n\n  **Not verified:** Example only.\n  ```\n\n",
    "-\t```markdown\n\t## Verification\n\t```\n\n",
    "1. ```markdown\n   ## Verification\n   ```\n\n",
    "1. Example output:\n2. ```markdown\n   ## Verification\n   ```\n\n",
    "___\n2. Example output:\n      ```markdown\n   ## Verification\n      ```\n\n",
    "- Example:\n    ```markdown\n  ## Verification\n    ```\n\n",
    "- Example:\ncontinued line\n    ```markdown\n  ## Verification\n    ```\n\n",
    "- Outer:\n  - Inner:\n    ```markdown\n    ## Verification\n    ```\n\n",
    "- ```markdown\n  ## Verification\n\n"
  ].freeze

  # The summary comes before Verification, so an example in it must not replace the real claim or the
  # absence of one.
  def test_an_example_in_the_summary_is_not_the_claim
    ["```markdown\n#{EXAMPLE}```\n\n", "<!--\n#{EXAMPLE}-->\n\n", "<!--\n```\n-->\n\n",
     "<pre>\n#{EXAMPLE}</pre>\n\n", "<pre lang=\"markdown\">\n#{EXAMPLE}</PRE>\n\n",
     "<pre>\n```\n</pre>\n\n", "<pre>## Verification</pre>\n\n"].each do |example|
      assert_equal [CLAIM], only_record(published(not_verified: CLAIM, summary: example))['not_verified']
      assert_equal 'proved', only_record(published(not_verified: 'Nothing.', summary: example))['status']
    end
  end

  # A fenced example inside a summary list item is still code, whether it starts on the marker line or below it.
  def test_a_fenced_example_in_a_summary_list_item_is_not_the_claim
    LIST_EXAMPLES.each do |example|
      assert_equal [CLAIM], only_record(published(not_verified: CLAIM, summary: example))['not_verified']
      assert_equal 'proved', only_record(published(not_verified: 'Nothing.', summary: example))['status']
    end
  end

  # Four leading spaces outside a list is an indented code block, so a lone fence line there stays closed.
  def test_an_indented_fence_outside_a_list_does_not_swallow_verification
    summary = "Example:\n\n    ```markdown\n\n"

    assert_equal [CLAIM], only_record(published(not_verified: CLAIM, summary:))['not_verified']
  end

  # A heading inside a verification check list stays inside the list item and does not end Verification.
  def test_a_heading_inside_a_verification_list_does_not_hide_the_claim
    ["- Checked the setup\n  ## Setup", "- Checked the setup\non the clean machine.\n  ## Setup"].each do |list|
      body = "<!-- shaka:begin -->\n## Verification\n\n#{list}\n\n**Not verified:** #{CLAIM}\n<!-- shaka:end -->"

      assert_equal [CLAIM], only_record(body)['not_verified']
    end
  end

  # Four leading spaces before <details open> is an indented code block, not a fold opener.
  def test_an_indented_details_tag_does_not_leave_a_fold_open
    summary = "Summary paragraph.\n\n    <details open>\n\n"

    assert_equal [CLAIM], only_record(published(not_verified: CLAIM, summary:))['not_verified']
  end

  # A Setext underline after a paragraph is not a list marker, so later indented code does not open a fence.
  def test_a_setext_underline_does_not_turn_indented_code_into_a_fence
    summary = "Example\n-\n\n    ```markdown\n  ## Verification\n\n"

    assert_equal 'UNKNOWN', only_record(published(not_verified: CLAIM, summary:))['status']
  end

  # A block that interrupts a list paragraph ends the list so later four-space text stays indented code.
  def test_an_html_block_interrupting_a_list_paragraph_keeps_a_later_heading_unknown
    ["- Example:\n<div>Further notes</div>\n\n    ```markdown\n  ## Verification\n    ```\n\n",
     "- <div>\n  continued\nunindented\n\n    ```markdown\n  ## Verification\n    ```\n\n",
     "- > ## Heading\ncontinued\n\n    ```markdown\n  ## Verification\n    ```\n\n"].each do |summary|
      assert_equal 'UNKNOWN', only_record(published(not_verified: CLAIM, summary:))['status']
    end
  end

  # A heading the author wrote outside code makes the region ambiguous, so the report says it cannot read it.
  def test_a_second_verification_heading_is_unknown
    assert_equal 'UNKNOWN', only_record(published(not_verified: CLAIM, summary: "## Verification ##\n\n"))['status']
    assert_equal 'UNKNOWN', only_record(published(not_verified: CLAIM, summary: "#{EXAMPLE}\n"))['status']
  end

  # A line that opens with inline code is a sentence, not a fence.
  def test_inline_code_at_the_start_of_a_line_is_not_a_fence
    summary = "``` `gh pr list` ``` still needs checking.\n\n"

    assert_equal [CLAIM], only_record(published(not_verified: CLAIM, summary:))['not_verified']
  end

  # A shorter fence line inside a longer fence is content, not the end of the block.
  def test_a_shorter_fence_inside_a_longer_one_does_not_close_it
    example = "````markdown\nAn unclosed fence:\n```ruby\n#{EXAMPLE}````\n\n"

    assert_equal 'proved', only_record(published(not_verified: 'Nothing.', summary: example))['status']
  end

  def test_a_line_in_a_custom_section_is_not_the_claim
    body = published(not_verified: 'Nothing.').sub('<!-- shaka:end -->',
                                                   "## Detail\n\n**Not verified:** Not a claim.\n<!-- shaka:end -->")

    assert_equal 'proved', only_record(body)['status']
  end
end

# Author-supplied details folds neither count as the helper's evidence fold nor hide a real claim.
class PrRecordReportFoldTest < Minitest::Test
  include PrRecordReportFixtures

  # The evidence fold the helper writes follows Verification; one the author wrote in the summary does not count.
  def test_an_evidence_fold_before_verification_is_the_authors
    fold = "<details>\n<summary>Evidence and limitations</summary>\n\n**Not verified:** Example only.\n\n</details>\n\n"

    assert_equal 'proved', only_record(published(not_verified: 'Nothing.', summary: fold))['status']
  end

  # A details item the author supplied folds inside the evidence; its text is not the helper's line.
  def test_an_authors_details_item_is_not_the_claim
    item = "<details>\n<summary>Example</summary>\n\n**Not verified:** Example only.\n\n</details>"
    fold = "<details>\n<summary>Evidence and limitations</summary>\n\n- Ran it.\n\n#{item}\n\n</details>\n"
    body = published(not_verified: 'Nothing.').sub('<!-- shaka:end -->', "#{fold}<!-- shaka:end -->")

    assert_equal 'proved', only_record(body)['status']
  end

  # An attributed nested details opener keeps its closing tag from popping the outer author details item.
  def test_a_nested_attributed_details_opener_stays_inside_the_authors_item
    ["<details open>\n<summary>Inner</summary>\n\nNote.\n\n</details>",
     "<details open=\"open\"><summary>Inner</summary>\n\nNote.\n\n</details>"].each do |inner|
      item = "<details>\n<summary>Example</summary>\n\n#{inner}\n\n**Not verified:** Example only.\n\n</details>"
      fold = "<details>\n<summary>Evidence and limitations</summary>\n\n- Ran it.\n\n#{item}\n\n</details>\n"
      body = published(not_verified: 'Nothing.').sub('<!-- shaka:end -->', "#{fold}<!-- shaka:end -->")

      assert_equal 'proved', only_record(body)['status']
    end
  end

  def test_a_single_line_attributed_details_item_does_not_hide_a_later_claim
    fold = "<details>\n<summary>Evidence and limitations</summary>\n\n<details open>Note</details>\n\n" \
           "**Not verified:** #{CLAIM}\n\n</details>\n"
    body = "<!-- shaka:begin -->\n## Verification\n\nValidated.\n\n#{fold}<!-- shaka:end -->"

    assert_equal [CLAIM], only_record(body)['not_verified']
  end

  # A closing details tag that shares its line with HTML content still closes an attributed summary fold.
  def test_an_attributed_summary_fold_closed_on_a_content_line_does_not_hide_the_claim
    ["<details open>\n<summary>Example output</summary>\n<p>Example output.</p></details>\n\n",
     "<details open>\n<summary>Outer</summary>\n<details open>\n<summary>Inner</summary>\n" \
     "<p>Example output.</p></details></details>\n\n"].each do |summary|
      assert_equal [CLAIM], only_record(published(not_verified: CLAIM, summary:))['not_verified']
      assert_equal 'proved', only_record(published(not_verified: 'Nothing.', summary:))['status']
    end
  end

  # A closing details tag inside an inline HTML comment does not pop an enclosing fold early.
  def test_a_commented_closing_details_tag_does_not_pop_the_evidence_fold
    item = "<details>\n<summary>Example</summary>\n\nExample output. <!-- </details> -->\n\n</details>"
    fold = "<details>\n<summary>Evidence and limitations</summary>\n\n#{item}\n\n**Not verified:** #{CLAIM}\n\n" \
           "</details>\n"
    body = "<!-- shaka:begin -->\n## Verification\n\nValidated.\n\n#{fold}<!-- shaka:end -->"

    assert_equal [CLAIM], only_record(body)['not_verified']
  end

  # Escaped or mid-line details text in a summary does not open a fold and hide the claim.
  def test_escaped_or_mid_line_details_text_does_not_hide_the_claim
    ["Use \\<details open> in examples.\n\n", "Wraps output in <details> blocks.\n\n"].each do |summary|
      assert_equal [CLAIM], only_record(published(not_verified: CLAIM, summary:))['not_verified']
    end
  end

  # A closing details tag inside a quoted HTML attribute does not pop an enclosing author fold.
  def test_a_closing_details_tag_in_a_quoted_attribute_does_not_expose_author_text
    ['<p title="Example </details>">Output.</p>', "<p title='Example </details>'>Output.</p>",
     '<p><span title="Example </details>">Output</span></p>'].each do |tag|
      item = "<details>\n<summary>Example</summary>\n\n#{tag}\n\n**Not verified:** Example only.\n\n</details>"
      fold = "<details>\n<summary>Evidence and limitations</summary>\n\n- Ran it.\n\n#{item}\n\n</details>\n"
      body = published(not_verified: 'Nothing.').sub('<!-- shaka:end -->', "#{fold}<!-- shaka:end -->")

      assert_equal 'proved', only_record(body)['status']
    end
  end
end

# The report counts what it read and lists the claims a maintainer may follow up.
class PrRecordReportTest < Minitest::Test
  include PrRecordReportFixtures

  def test_markdown_lists_claims_and_names_what_it_could_not_read
    pulls = [pull(3, published(not_verified: CLAIM), '2026-11-29T10:00:00Z'),
             pull(1, published(not_verified: 'Nothing.')), pull(2, 'Written without Shaka.'),
             pull(4, published(not_verified: 'Edited by a fork.')).merge('isCrossRepository' => true)]

    output = run_report(pulls)

    assert_includes output, 'Of 4 merged pull requests, 1 left a claim unproven, 1 reported no unproven claim, ' \
                            '1 could not be read (UNKNOWN), and 1 came from forks'
    assert_includes output, "- [#3](https://github.com/shakacode/shaka/pull/3), merged 2026-11-29: #{CLAIM}"
    assert_includes output, 'UNKNOWN: [#2](https://github.com/shakacode/shaka/pull/2)'
    refute_includes output, 'Edited by a fork.'
  end

  def test_json_keeps_one_record_per_pull_request_in_merge_order
    pulls = [pull(2, published(not_verified: CLAIM), '2026-11-29T10:00:00Z'),
             pull(1, published(not_verified: 'Nothing.'))]

    report = JSON.parse(run_report(pulls, '--format', 'json', '--limit', '2'))

    assert_equal([1, 2], report['records'].map { |record| record['number'] })
    assert report['truncated']
  end

  # GitHub's search returns at most 1,000 pull requests even when --limit asks for more.
  def test_a_search_at_githubs_cap_says_to_narrow_the_dates
    pulls = Array.new(1000) { |index| pull(index + 1, 'Written without Shaka.') }

    output = run_report(pulls, '--limit', '1500')

    assert_includes output, "GitHub's search stopped at 1000 pull requests; narrow the dates."
  end

  def test_refuses_a_missing_start_with_its_own_usage
    _output, error = capture_io { assert_equal 1, Shaka::PrRecordReport.run(%w[report --repository shakacode/shaka]) }

    assert_includes error, 'Usage: shaka pr-record report'
  end
end
