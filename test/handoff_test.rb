# frozen_string_literal: true

require_relative 'handoff_helper'

class HandoffTest < Minitest::Test
  include HandoffHarness

  def test_a_labeled_current_pr_owes_nothing
    result = handoff

    assert_empty result.fetch('owed')
    assert_equal 'status', result.keys.first
    assert_equal "PR #42 OPEN head #{HEAD[0, 7]} · awaiting-resume · required checks 1 pass · " \
                 "walkthrough #{HEAD[0, 7]} · WIP #{HEAD[0, 7]} · usage #{HEAD[0, 7]}", result['status']
  end

  def test_a_hold_label_is_reported_without_owing_anything
    result = handoff(labels: %w[awaiting-resume hold])

    assert_includes result.fetch('status'), 'held by hold'
    assert_empty result.fetch('owed')
    assert(result.fetch('notes').any? { |note| note.include?('`merge` refuses it until a person removes the label') })
  end

  def test_an_open_pr_without_an_attention_label_owes_one
    result = handoff(labels: ['bug'])

    assert_equal 'no awaiting label', result['status'][/no awaiting label/]
    assert(result['owed'].any? { |item| item.include?('attention') })
  end

  def test_a_session_something_will_wake_needs_no_label
    result = handoff(labels: [], woken_by: 'background watcher', required_labels: ['qa-approved'])

    assert_empty result['owed']
    assert_includes result['status'], 'woken by background watcher'
  end

  def test_a_blank_wake_source_is_refused
    error = assert_raises(Shaka::Error) { handoff(labels: [], woken_by: '  ') }

    assert_includes error.message, '--woken-by needs a name'
  end

  def test_a_wake_source_does_not_excuse_a_leftover_label
    result = handoff(labels: ['awaiting-resume'], woken_by: 'background watcher')

    assert(result['owed'].any? { |item| item.include?('Remove awaiting-resume') })
  end

  def test_a_check_whose_state_and_bucket_disagree_is_not_passing
    result = handoff(labels: ['awaiting-merge-approval'],
                     checks: [{ 'name' => 'validate', 'state' => 'FAILURE', 'bucket' => 'pass' }])

    assert(result['owed'].any? { |item| item.include?('not all passing') })
  end

  def test_a_copied_walkthrough_from_another_account_is_ignored
    result = handoff(reviews: [walkthrough(HEAD), walkthrough(OLD, author: 'outsider')])

    assert_empty result['owed']
  end

  def test_two_attention_labels_are_owed_as_one_decision
    result = handoff(labels: %w[awaiting-answer awaiting-resume])

    assert(result['owed'].any? { |item| item.include?('exactly one') })
  end

  def test_merge_approval_while_required_checks_are_pending_is_owed
    %w[awaiting-merge-approval Awaiting-Merge-Approval].each do |label|
      result = handoff(labels: [label], checks: [check('pending')])

      assert(result['owed'].any? { |item| item.include?('awaiting-merge-approval') }, label)
    end
  end

  def test_a_moved_head_is_owed
    result = handoff(expected: OLD)

    assert(result['owed'].any? { |item| item.include?('head moved') })
  end

  def test_a_head_that_moves_during_the_reads_is_owed
    result = handoff(final_head: OLD)

    assert(result['owed'].any? { |item| item.include?('while handoff read it') })
  end

  def test_a_cleared_revision_cell_counts_as_missing
    cleared = description.sub(/^\| Revision \| .* \|$/, '| Revision |  |')

    assert(handoff(body: cleared).fetch('owed').any? { |item| item.include?('WIP Details is missing') })
  end

  def test_a_missing_or_stale_wip_note_is_owed
    assert(handoff(body: 'no note').fetch('owed').any? { |item| item.include?('WIP Details is missing') })

    stale_heads = [OLD, OLD[0, 7], 'UNKNOWN'].map { |head| "fix/#{HEAD} @ #{head}" }
    ["feature @ #{OLD}", *stale_heads].each do |revision|
      stale = handoff(body: description(WIP.merge('revision' => revision)))
      assert(stale['owed'].any? { |item| item.include?('WIP Details names') }, revision)
    end
  end

  def test_a_walkthrough_for_an_older_head_is_owed_but_a_missing_one_is_only_noted
    assert(handoff(reviews: [walkthrough(OLD)]).fetch('owed').any? { |item| item.include?('walkthrough') })

    missing = handoff(reviews: [])
    assert_empty missing['owed']
    assert(missing['notes'].any? { |item| item.include?('No walkthrough') })
  end

  def test_the_latest_walkthrough_wins
    result = handoff(reviews: [walkthrough(OLD), walkthrough(HEAD)])

    assert_empty result['owed']
  end

  def test_a_closed_pr_owes_nothing_and_reads_no_labels
    result = handoff(state: 'MERGED', labels: nil, reviews: nil)

    assert_empty result['owed']
    assert_equal "PR #42 MERGED head #{HEAD[0, 7]}", result['status']
  end

  def test_owed_work_exits_with_its_own_status
    assert_equal 0, Shaka::Handoff.exit_status(handoff)
    assert_equal Shaka::Handoff::OWED_EXIT, Shaka::Handoff.exit_status(handoff(labels: []))
  end

  def test_the_head_is_optional_for_a_resumed_session
    result = handoff(expected: nil)

    assert_empty result['owed']
  end
end

# Handoff reads only evidence Shaka controls: commit-bound reviews and its own description region.
class HandoffEvidenceTest < Minitest::Test
  include HandoffHarness

  def test_a_walkthrough_whose_footer_disagrees_with_its_commit_does_not_count
    result = handoff(reviews: [walkthrough(HEAD, commit: OLD)])

    assert(result['notes'].any? { |item| item.include?('No walkthrough') })
  end

  def test_a_wip_note_outside_the_managed_region_does_not_count
    body = "#{HandoffFixtures.rendered}\n\n#{Shaka::Publishing::OPEN_MARK}\nsummary#{Shaka::Publishing::CLOSE_MARK}"

    assert(handoff(body:).fetch('owed').any? { |item| item.include?('WIP Details is missing') })
  end

  def test_reversed_markers_hold_no_managed_region
    marks = [Shaka::Publishing::CLOSE_MARK, Shaka::Publishing::OPEN_MARK]
    body = "#{marks.join("\n")}\n#{HandoffFixtures.rendered}"

    assert(handoff(body:).fetch('owed').any? { |item| item.include?('WIP Details is missing') })
  end
end

class HandoffCliTest < Minitest::Test
  COMMAND = SHAKA_COMMAND

  # The flag is refused before any GitHub client exists, so this runs offline.
  def test_handoff_without_a_trusted_ref_is_refused
    _output, error, status = Open3.capture3(*COMMAND, 'handoff', 'owner/repo', '1')

    refute_predicate status, :success?
    assert_includes error, 'handoff requires --ref'
  end

  def test_woken_by_is_refused_outside_handoff
    _output, error, status = Open3.capture3(*COMMAND, 'attention', 'owner/repo', '1', '--state', 'none',
                                            '--woken-by', 'watcher')

    refute_predicate status, :success?
    assert_includes error, '--woken-by is only for handoff'
  end
end

# Whether a missing walkthrough is owed depends on walkthrough.publish and a recorded request.
class HandoffWalkthroughDueTest < Minitest::Test
  include HandoffHarness

  # Without trusted settings the gate keeps the earlier rule, as walkthrough.publish: always does.
  def test_merge_approval_without_a_walkthrough_is_owed_where_every_pr_gets_one
    result = handoff(labels: ['awaiting-merge-approval'], reviews: [])

    assert(result['owed'].any? { |item| item.include?('Publish a walkthrough') })
  end

  # Under the on_request default a PR without a walkthrough owes none, until this account records a request.
  REQUEST = { 'user' => { 'login' => 'shaka-agent' },
              'body' => "#{Shaka::WalkthroughDue::REQUEST_MARKER}\nAsked." }.freeze

  def test_a_walkthrough_is_owed_only_once_requested
    quiet = on_request
    refute(quiet['owed'].any? { |item| item.include?('walkthrough') })
    refute_includes quiet['status'], 'walkthrough'

    assert(on_request(comments: [REQUEST])['owed'].any? { |item| item.include?('Publish a walkthrough') })
  end

  # A PR body or another account's comment can be edited by people the gate must not trust.
  def test_only_this_accounts_request_counts
    contributor = REQUEST.merge('user' => { 'login' => 'contributor' })
    refute(on_request(comments: [contributor])['owed'].any? { |item| item.include?('walkthrough') })
  end

  # An earlier walkthrough keeps every later head owing one, even when its footer no longer binds it.
  def test_an_earlier_walkthrough_keeps_one_due
    owed = on_request(reviews: [walkthrough(HEAD, commit: OLD)])['owed']
    assert(owed.any? { |item| item.include?('Publish a walkthrough') })
  end

  def on_request(**changes)
    handoff(labels: ['awaiting-merge-approval'], reviews: [], walkthrough_publish: 'on_request', **changes)
  end
end

# A person sent to merge a draft finds that GitHub cannot merge it.
class HandoffDraftTest < Minitest::Test
  include HandoffHarness

  def test_merge_approval_on_a_draft_is_owed
    result = handoff(labels: ['awaiting-merge-approval'], draft: true)

    assert(result['owed'].any? { |item| item.include?('draft') }, result['owed'].inspect)
  end

  def test_a_draft_waiting_on_something_else_owes_nothing_for_being_a_draft
    assert_empty handoff(draft: true).fetch('owed')
  end
end

class QaHandoffPrecedenceTest < Minitest::Test
  include HandoffHarness

  def test_an_active_hold_takes_precedence_over_qa
    result = handoff(labels: %w[awaiting-qa hold], required_labels: ['qa-approved'])

    assert result['qaRequired']
    assert_includes result.fetch('status'), 'held by hold'
    refute result.key?('requiredLabelsPending')
    assert_empty result.fetch('owed')
  end

  def test_a_pending_decision_takes_precedence_over_qa
    result = handoff(labels: ['awaiting-answer'], required_labels: ['qa-approved'])

    assert_includes result.fetch('status'), 'awaiting-answer'
    refute result.key?('requiredLabelsPending')
  end

  def test_existing_qa_wait_owes_action_when_required_checks_fail
    check = { 'name' => 'validate', 'state' => 'FAILURE', 'bucket' => 'fail' }
    result = handoff(labels: ['awaiting-qa'], required_labels: ['qa-approved'], checks: [check])

    assert_equal Shaka::Handoff::OWED_EXIT, Shaka::Handoff.exit_status(result)
    assert_includes result.fetch('owed'), 'awaiting-qa is set while required checks are not all passing.'
  end

  def test_a_flagged_draft_owes_its_qa_record_until_shaka_records_it
    result = handoff(draft: true, qa_expected: true)

    assert_equal Shaka::Handoff::OWED_EXIT, Shaka::Handoff.exit_status(result)
    assert(result.fetch('owed').any? { |item| item.include?('no QA decision record') })
    refute result.key?('qaRequired')

    recorded = handoff(draft: true, qa_expected: true, required_labels: ['qa-approved'])

    assert recorded.fetch('qaRequired')
    assert_empty recorded.fetch('owed')
  end

  def test_a_draft_with_a_qa_wait_owes_action
    result = handoff(labels: ['awaiting-qa'], required_labels: ['qa-approved'], draft: true)

    assert_equal Shaka::Handoff::OWED_EXIT, Shaka::Handoff.exit_status(result)
    assert(result.fetch('owed').any? { |item| item.include?('awaiting-qa is set on a draft') })
  end

  def test_qa_wait_owes_required_checkpoint_and_walkthrough
    result = handoff(labels: ['awaiting-qa'], required_labels: ['qa-approved'], post_implementation: {},
                     reviews: [], walkthrough_publish: 'always')

    assert_equal Shaka::Handoff::OWED_EXIT, Shaka::Handoff.exit_status(result)
    assert(result.fetch('owed').any? { |item| item.include?('Publish a walkthrough') })
    assert(result.fetch('owed').any? { |item| item.include?('Checkpoint is missing') })
  end

  def test_qa_wait_names_all_pending_approval_labels
    result = handoff(labels: ['awaiting-qa'], required_labels: %w[qa-approved design-approved])

    assert_equal %w[qa-approved design-approved], result.fetch('requiredLabelsPending')
    assert_includes result.fetch('status'), 'waiting for required labels: qa-approved, design-approved'
    assert_empty result.fetch('owed')
  end
end

class HandoffDescriptionBlockersTest < Minitest::Test
  include HandoffHarness

  WARNING = "#{Shaka::MergeWarningRegion::OPEN}\n#{Shaka::MergeWarningRegion::AWAITING_MARKER}\n" \
            "> **#{Shaka::MergeWarningRegion::AWAITING.first}**\n#{Shaka::MergeWarningRegion::CLOSE}\n\n".freeze

  def merge_handoff(body) = handoff(labels: ['awaiting-merge-approval'], body:)

  def test_merge_approval_with_a_warning_banner_is_owed
    result = merge_handoff("#{WARNING}#{description}")

    assert(result['owed'].any? { |item| item.include?('merge warning banner') }, result['owed'].inspect)
    assert_includes result['status'], 'merge warning'
  end

  def test_merge_approval_with_open_decisions_is_owed
    result = merge_handoff(description(WIP, 'decisions' => ['Ship as-is?']))

    assert(result['owed'].any? { |item| item.include?('Decisions to make') })
    assert_includes result['status'], 'open decisions'
  end

  def test_merge_approval_with_both_warning_and_open_decisions_owes_both
    both = merge_handoff("#{WARNING}#{description(WIP, 'decisions' => ['Ship as-is?'])}")

    assert(both['owed'].any? { |item| item.include?('merge warning banner') })
    assert(both['owed'].any? { |item| item.include?('Decisions to make') })
  end

  def test_malformed_warning_markers_are_owed_under_merge_approval
    broken = merge_handoff("#{Shaka::MergeWarningRegion::OPEN}\n#{description}")

    assert(broken['owed'].any? { |item| item.include?('malformed merge warning') }, broken['owed'].inspect)
  end

  def test_malformed_managed_region_markers_are_owed_under_merge_approval
    broken = merge_handoff("#{Shaka::Publishing::OPEN_MARK}\n#{description}")

    assert(broken['owed'].any? { |item| item.include?('malformed Shaka managed-region') }, broken['owed'].inspect)
    assert_includes broken['status'], 'malformed description'
  end

  def test_unwrapped_or_outside_decisions_marker_is_owed_under_merge_approval
    ["#{Shaka::PublicationSections::MARKER}\n## Decisions to make\n- Ship?",
     "#{description}\n\n#{Shaka::PublicationSections::MARKER}\n## Decisions to make\n- Ship?"].each do |body|
      result = merge_handoff(body)
      assert(result['owed'].any? { |item| item.include?('Decisions to make') }, result['owed'].inspect)
      assert_includes result['status'], 'open decisions'
    end
  end

  def test_warning_banner_and_decisions_are_not_owed_while_awaiting_an_answer
    body = "#{WARNING}#{description(WIP, 'decisions' => ['Ship as-is?'])}"

    assert_empty handoff(labels: ['awaiting-answer'], body:).fetch('owed')
  end
end
