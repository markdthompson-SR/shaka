# frozen_string_literal: true

require_relative 'local_review_commit_publish_test'

# Builds history whose lines are recorded a second apart and publishes it through the publisher's own comment.
module LocalReviewHistoryFitSteps
  include LocalReviewCommentFixture

  LIMIT = Shaka::LocalReviewLoopComment::LIMIT
  ATTESTATION = %r{\AREVIEWED #{LocalReviewCommentFixture::HEAD} BY openai/codex EFFORT UNKNOWN FINDINGS \d+\z}

  private

  def stamp(second) = format('2026-12-05T07:%<minute>02d:%<second>02dZ', minute: second / 60, second: second % 60)

  # One finding whose note took each value in turn, recorded a second apart unless `times` says otherwise.
  def noted(head, notes, start: 0, times: notes.each_index.map { |index| stamp(start + index) })
    records = notes.zip(times).map { |note, time| [NIT.merge('note' => note, 'recorded_at' => time)] }
    round(head, findings: records.last, earlier_findings: records[0...-1])
  end

  def assessment(rationale)
    { 'id' => 'A1', 'finding' => 'F1', 'remedy' => 'harmful', 'attention' => 'none',
      'by' => { 'name' => 'example-maintainer', 'role' => 'maintainer' }, 'rationale' => rationale,
      'recorded_at' => stamp(0) }
  end

  # Pads the newest report until the main comment, with every history line whole and every older
  # report already moved, exceeds the limit by `by` characters.
  def overflow(content, by:)
    last = content.fetch('rounds').last
    pad(last, 'x')
    pad(last, 'x' * (LIMIT - whole_size(content) + by + 1))
    assert_equal LIMIT + by, whole_size(content)
    content
  end

  def pad(round, body) = round['report'] = report(round.fetch('head'), body:, findings: round.fetch('findings').size)

  # The main comment as the publisher builds it, with every history line whole and every older report moved.
  def whole_size(content)
    comment = loop_comment(content)
    comment.send(:main_part, commits(comment).size - 1).size
  end

  def loop_comment(content)
    Shaka::LocalReviewPublisher.new(content, LocalReviewCommitPublishTest::Timeline.new, 'o/r').send(:loop_comment)
  end

  def commits(comment) = comment.instance_variable_get(:@commits)

  def timeline_with_prior_ledger
    github = LocalReviewCommitPublishTest::Timeline.new
    def github.issue_comments
      [{ 'id' => 42, 'created_at' => '2026-12-05T07:00:00Z', 'user' => { 'login' => viewer_login },
         'body' => "<!-- shaka:reply:local-review-loop-#{'a' * 12}-#{'b' * 12} -->\n" \
                   "REVIEWED #{'a' * 40} BY openai/codex EFFORT UNKNOWN FINDINGS 0\n" }]
    end
    github
  end

  def plain(html) = CGI.unescapeHTML(html.gsub(%r{</?code>}, ''))

  def publish(content, github = LocalReviewCommitPublishTest::Timeline.new)
    Shaka::LocalReviewPublisher.new(content, github, 'o/r').publish
    key, body = github.replies.first
    assert_operator "<!-- shaka:reply:#{key} -->\n#{body}".length, :<=, LIMIT
    assert_match(ATTESTATION, body.lines.last.strip)
    body
  end
end

# History lines stay whole while the main comment fits GitHub's limit; past it they shorten, then are
# counted, and the comment still closes with its attestation.
class LocalReviewHistoryFitTest < Minitest::Test
  include LocalReviewHistoryFitSteps

  SHORTENED = 'changed: note (values in the private ledger)'

  def test_a_comment_with_room_shows_every_value_and_assessment_field_whole
    first = 'a' * 7_000
    second = 'b' * 7_000
    rationale = 'r' * 7_000
    content = { 'rounds' => [noted(HEAD, [first, second])], 'assessments' => [assessment(rationale)] }

    body = publish(content)

    assert_includes body, "note: `#{first}` → `#{second}`"
    assert_includes body, "rationale: `#{rationale}`"
    refute_includes body, 'private ledger'
  end

  def test_a_comment_one_character_over_shortens_only_the_oldest_change
    notes = %w[a b c].map { |letter| letter * 4_000 }
    content = overflow({ 'rounds' => [noted(HEAD, notes)] }, by: 1)

    body = publish(content, timeline_with_prior_ledger)

    assert_includes body, '**Reviewer starts:** at least 1 (1 completed)'
    assert_includes body, '[Earlier attested review ledger](https://github.com/o/r/pull/7#issuecomment-42)'
    assert_includes body, "note: `#{notes[1]}` → `#{notes[2]}`"
    refute_includes body, "`#{notes[0]}`"
    assert_equal 1, body.scan(SHORTENED).size
  end

  def test_changes_past_the_room_shortened_lines_free_are_counted
    content = overflow({ 'rounds' => [disposition_changes(20)] }, by: 1_000)

    body = plain(publish(content))

    assert_includes body, "was recorded #{stamp(19)}"
    refute_includes body, "was recorded #{stamp(0)}"
    assert_match(/^- \d+ earlier triage changes stay in the private ledger; this comment has no room for them\.$/,
                 body)
  end

  def test_a_comment_that_cannot_fit_without_history_still_refuses
    content = overflow({ 'rounds' => [noted(HEAD, %w[a b])] }, by: 5_000)

    error = assert_raises(Shaka::Error) { publish(content) }
    assert_includes error.message, '65536'
  end

  # The main comment's own text outgrows a continuation's by more than the archive room, so a report no
  # continuation can hold would not fit beside the newest one even with every history line counted.
  def test_a_report_no_continuation_can_hold_is_refused_before_any_write
    content = { 'rounds' => [round(EARLIER), round(report: report(body: 'x'))],
                'assessments' => [assessment('r' * 13_000)] }
    overflow_continuation(content)
    github = LocalReviewCommitPublishTest::Timeline.new

    assert_raises(Shaka::Error) { Shaka::LocalReviewPublisher.new(content, github, 'o/r').publish }
    assert_empty github.replies
  end

  private

  def disposition_changes(count)
    records = Array.new(count + 1) do |index|
      disposition = index.even? ? 'documented' : 'dismissed'
      [NIT.merge('disposition' => disposition, 'note' => 'Same', 'recorded_at' => stamp(index))]
    end
    round(HEAD, findings: records.last, earlier_findings: records[0...-1])
  end

  # Pads the earlier report until its continuation is one character over that comment's limit.
  def overflow_continuation(content)
    earlier = content['rounds'].first
    earlier['report'] = report(EARLIER, body: 'y')
    comment = loop_comment(content)
    size = comment.send(:earlier_parts, commits(comment).take(1)).first.size
    earlier['report'] = report(EARLIER, body: 'y' * (LIMIT - Shaka::LocalReviewLoopComment::ARCHIVE_ROOM + 2 - size))
  end
end

# Space goes first from the change recorded earliest, whichever section or reviewed commit holds it.
class LocalReviewHistoryOrderTest < Minitest::Test
  include LocalReviewHistoryFitSteps

  def test_the_most_recently_recorded_change_stays_whole_across_reviewed_commits
    older = %w[c d].map { |letter| letter * 7_000 }
    newer = %w[e f].map { |letter| letter * 7_000 }
    # The earlier commit's batch was re-recorded after the later commit's.
    rounds = [noted(EARLIER, newer, start: 10), noted(HEAD, older, start: 0)]

    body = publish(overflow({ 'rounds' => rounds }, by: 1))

    assert_includes body, "note: `#{newer[0]}` → `#{newer[1]}`"
    refute_includes body, "`#{older[0]}`"
  end

  def test_the_earliest_change_shortens_first_across_both_sections
    notes = %w[c d].map { |letter| letter * 4_000 }
    content = { 'rounds' => [noted(HEAD, notes, start: 5)], 'assessments' => [assessment('r' * 4_000)] }

    body = publish(overflow(content, by: 1))

    assert_includes body, "note: `#{notes[0]}` → `#{notes[1]}`"
    assert_includes body, 'other fields stay in the private ledger'
    refute_includes body, 'r' * 4_000
  end

  def test_recording_times_with_offsets_compare_as_instants
    notes = %w[a b c].map { |letter| letter * 4_000 }
    # 10:00+02:00 is 08:00 UTC, so the change to b came before the 09:30 UTC change to c.
    times = %w[2026-12-05T07:00:00Z 2026-12-05T10:00:00+02:00 2026-12-05T09:30:00Z]

    body = publish(overflow({ 'rounds' => [noted(HEAD, notes, times:)] }, by: 1))

    assert_includes body, "note: `#{notes[1]}` → `#{notes[2]}`"
    refute_includes body, "`#{notes[0]}`"
  end

  # F1 left at the next triage, whose latest record is 09:30 UTC; the change to F2 came at 08:00 UTC.
  def test_a_removed_finding_takes_the_latest_instant_of_the_next_triage
    earlier = [NIT.merge('recorded_at' => stamp(0)), NIT.merge('id' => 'F2', 'recorded_at' => stamp(0))]
    current = [NIT.merge('id' => 'F2', 'class' => 'risk', 'recorded_at' => '2026-12-05T10:00:00+02:00'),
               NIT.merge('id' => 'F3', 'recorded_at' => '2026-12-05T09:30:00Z')]

    body = publish(overflow({ 'rounds' => [round(HEAD, findings: current, earlier_findings: [earlier])] }, by: 1))

    assert_includes body, 'absent from the next triage'
    refute_includes body, '`nit` → `risk`'
    assert_includes body, '- 1 earlier triage changes stay in the private ledger'
  end
end
