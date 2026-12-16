# frozen_string_literal: true

require_relative 'post_implementation_publication_test'

module PostImplementationDispositionFixture
  include PostImplementationPublicationFixture

  def disposition(recommendation)
    { 'head' => 'a' * 40, 'recommendation' => recommendation,
      'reason' => 'The implementation works, but the completed approach costs too much.',
      'next_action' => 'Propose the smaller alternative to the maintainer.' }
  end

  def assert_owner_decision(github, result)
    body = github.bodies.first.first
    assert_includes body, '**Reviewer verdict:** Proceed'
    assert_includes body, "## Recommendation: #{result['disposition']['recommendation']}"
    assert_includes body, result['disposition']['reason']
    assert_includes body, "**Next:** #{result['disposition']['next_action']}"
    assert_equal 1, body.scan('Merge checks still apply.').size
  end

  def accepted(*concerns)
    concerns.map { |concern| { 'concern' => concern, 'decision' => 'Justin accepted this in chat on 2026-10-11.' } }
  end

  def verification(result, conclusion, concerns)
    report = JSON.parse(File.read(result['report'])).merge('conclusion' => conclusion, 'concerns' => concerns)
    File.write(result['report'], JSON.generate(report))
  end
end

class PostImplementationDispositionTest < Minitest::Test
  include PostImplementationDispositionFixture

  def test_owner_can_reconsider_or_reject_a_successfully_verified_implementation
    ['Reconsider approach', 'Do not merge', 'Revise before merge'].each do |recommendation|
      with_result do |result, path|
        result['disposition'] = disposition(recommendation)
        github, status = publish(result, path)
        assert_equal 0, status
        assert_owner_decision(github, result)
        assert_raises(Shaka::Error) { Shaka::PostImplementationEvidence.new(github).call('a' * 40) }
        assert_equal recommendation, Shaka::PostImplementationEvidence.new(github).recommendation('a' * 40)
      end
    end
  end

  def test_merge_disposition_keeps_the_product_checkpoint_separate_from_authority
    with_result do |result, path|
      result['disposition'] = disposition('Merge').merge('reason' => 'The verified fix meets the original request.',
                                                         'next_action' => 'Finish required checks and Ask handoff.')
      github, status = publish(result, path)
      assert_equal 0, status
      assert_owner_decision(github, result)
      assert_equal 'ready', Shaka::PostImplementationEvidence.new(github).call('a' * 40)['basis']
      assert_equal 'Merge', Shaka::PostImplementationEvidence.new(github).recommendation('a' * 40)
    end
  end

  def test_ready_checkpoint_lists_pr_numbers_in_the_squash_message
    with_result do |result, path|
      result['disposition'] = disposition('Merge')
      define_singleton_method(:message_file) do |content_path|
        super(content_path).tap { |message| File.write(message, JSON.generate(title: 'T', body: 'Ends #1242.')) }
      end
      _github, status, output = publish(result, path)

      assert_equal 0, status
      assert_equal ['#1242'], JSON.parse(output).dig('squash_message_references', 'references')
    end
  end

  def test_ready_checkpoint_collapses_the_squash_message
    with_result do |result, path|
      result['disposition'] = disposition('Merge')
      github, = publish(result, path)
      body = github.bodies.first.first
      visible = body.split('<details>', 2).first

      refute_includes visible, '```'
      assert_includes body, "<details>\n<summary>Squash commit message</summary>\n\n" \
                            "#{Shaka::SquashComment::SQUASH_MARK}\n"
      assert_match(%r{<summary>Squash commit message</summary>.*```\n\n</details>}m, body)
    end
  end
end

class PostImplementationDispositionValidationTest < Minitest::Test
  include PostImplementationDispositionFixture

  def test_owner_cannot_use_merge_to_override_a_blocked_verification
    [['Proceed', ['Acceptance is unresolved.']], ['Simplify/reframe', []],
     ['Do not merge', []]].each do |conclusion, concerns|
      with_result do |result, path|
        verification(result, conclusion, concerns)
        result['disposition'] = disposition('Merge')
        github, status = publish(result, path)
        assert_equal 1, status
        assert_empty github.bodies
      end
    end
  end

  def test_disposition_for_an_older_head_cannot_be_published
    with_result do |result, path|
      result['disposition'] = disposition('Merge').merge('head' => 'b' * 40)
      github, status = publish(result, path)
      assert_equal 1, status
      assert_empty github.bodies
    end
  end

  def test_invalid_dispositions_cannot_publish_a_ready_attestation
    [nil, [], disposition('Ship'), disposition('Merge').except('reason'),
     disposition('Revise before merge').except('next_action'),
     disposition('Merge').merge('next_action' => ' ')].each do |invalid|
      with_result do |result, path|
        result['disposition'] = invalid
        github, status = publish(result, path)
        assert_equal 1, status
        assert_empty github.bodies
      end
    end
  end

  def test_merge_without_a_next_action_publishes_no_next_line
    with_result do |result, path|
      result['disposition'] = disposition('Merge').merge('next_action' => nil)
      github, status = publish(result, path)
      body = github.bodies.first.first
      visible = body.split('<details>', 2).first

      assert_equal 0, status
      refute_includes body, '**Next:**'
      assert_includes visible, "## Recommendation: Merge\n\n#{result['disposition']['reason']}\n\n**Reviewer verdict:**"
    end
  end

  def test_reviewer_summary_moves_into_details_beside_the_owner_reason
    with_result do |result, path|
      result['disposition'] = disposition('Merge')
      github, = publish(result, path)
      visible, details = github.bodies.first.first.split('<details>', 2)
      summary = 'Useful change'

      assert_includes visible, "**Reviewer verdict:** Proceed, no unresolved concerns.\n"
      refute_includes visible, summary
      assert_includes details, "Reviewer summary: #{summary}"
    end
  end

  def test_failed_or_opted_out_verification_cannot_have_a_completed_disposition
    %w[not_completed opted_out].each do |state|
      with_result do |result, path|
        result.merge!('status' => state, 'reason' => 'No product verification completed.',
                      'disposition' => disposition('Merge'))
        github, status = publish(result, path)
        assert_equal 1, status
        assert_empty github.bodies
      end
    end
  end
end

class PostImplementationAcceptedConcernTest < Minitest::Test
  include PostImplementationDispositionFixture

  def merge_with(result, conclusion, concerns, acceptance)
    verification(result, conclusion, concerns)
    result['disposition'] = disposition('Merge').merge('accepted_concerns' => acceptance)
  end

  def test_merge_is_ready_when_the_maintainer_accepted_every_listed_concern
    with_result do |result, path|
      merge_with(result, 'Proceed', ['Frequency is unknown.'], accepted('Frequency is unknown.'))
      github, status = publish(result, path)
      body = github.bodies.first.first

      assert_equal 0, status
      assert_includes body, '**Reviewer verdict:** Proceed, no unresolved concerns.'
      assert_includes body, '- Frequency is unknown. — Decision: Justin accepted this in chat on 2026-10-11.'
      assert_includes body, 'not who made it'
      assert_equal 'ready', Shaka::PostImplementationEvidence.new(github).call('a' * 40)['basis']
    end
  end

  def assert_refused(conclusion, concerns, acceptance)
    with_result do |result, path|
      merge_with(result, conclusion, concerns, acceptance)
      github, status = publish(result, path)
      assert_equal 1, status, acceptance.inspect
      assert_empty github.bodies
    end
  end

  def test_merge_stays_refused_while_any_concern_lacks_a_decision
    first, last = concerns = ['Frequency is unknown.', 'The flag has no test.']
    [accepted(first), [], [{ 'concern' => first, 'decision' => ' ' }, *accepted(last)],
     accepted(*concerns, 'A concern the report never listed.'), accepted(first, *concerns),
     'all', [first]].each { |acceptance| assert_refused('Proceed', concerns, acceptance) }
  end

  def test_a_decision_cannot_hide_or_imitate_the_published_comment
    concern = 'Frequency is unknown.'
    ["Fine.\n\n**Unresolved concerns:**", 'Fine. <!--', 'Fine. ```'].each do |decision|
      assert_refused('Proceed', [concern], [{ 'concern' => concern, 'decision' => decision }])
    end
  end

  def test_acceptance_cannot_override_a_blocking_conclusion
    ['Simplify/reframe', 'Do not merge'].each do |conclusion|
      assert_refused(conclusion, ['Too costly.'], accepted('Too costly.'))
    end
  end

  AWAITING = Shaka::PostImplementationReport::AWAITING_DECISION

  def awaiting_with(result, conclusion, concerns, acceptance = [])
    merge_with(result, conclusion, concerns, acceptance)
    result['disposition']['recommendation'] = AWAITING
  end

  def test_owner_can_recommend_merge_after_the_maintainer_settles_the_verdict
    [['Simplify/reframe', ['Too costly.']], ['Simplify/reframe', []], ['Proceed', ['Frequency is unknown.']]]
      .each { |conclusion, concerns| assert_awaiting(conclusion, concerns) }
  end

  def test_owner_can_wait_on_a_question_the_reviewer_did_not_raise
    assert_awaiting('Proceed', [])
    assert_awaiting('Proceed', ['Frequency is unknown.'], accepted('Frequency is unknown.'))
  end

  def assert_awaiting(conclusion, concerns, acceptance = [])
    with_result do |result, path|
      awaiting_with(result, conclusion, concerns, acceptance)
      github, status = publish(result, path)
      evidence = Shaka::PostImplementationEvidence.new(github)

      assert_equal 0, status, conclusion
      assert_includes github.bodies.first.first, "## Recommendation: #{AWAITING}"
      assert_raises(Shaka::Error) { evidence.call('a' * 40) }
      assert_equal AWAITING, evidence.recommendation('a' * 40)
    end
  end

  def test_merge_after_maintainer_decision_cannot_override_do_not_merge
    with_result do |result, path|
      awaiting_with(result, 'Do not merge', ['Frequency is unknown.'])
      github, status = publish(result, path)
      assert_equal 1, status
      assert_empty github.bodies
    end
  end

  def test_other_recommendations_stay_blocked_and_show_the_remaining_concern
    with_result do |result, path|
      merge_with(result, 'Proceed', ['Frequency is unknown.', 'The flag has no test.'],
                 accepted('Frequency is unknown.'))
      result['disposition']['recommendation'] = 'Revise before merge'
      github, = publish(result, path)
      body = github.bodies.first.first

      assert_includes body, "**Unresolved concerns:**\n\n- The flag has no test."
      assert_includes body, '- Frequency is unknown. — Decision:'
      assert_raises(Shaka::Error) { Shaka::PostImplementationEvidence.new(github).call('a' * 40) }
    end
  end
end

class PostImplementationVerdictOverrideTest < Minitest::Test
  include PostImplementationDispositionFixture

  OVERRIDE = 'Justin chose to keep all fixes and ship this head in chat on 2026-12-06.'
  CONCERN = 'Fallback continuity needs a maintainer decision.'

  def override_disposition(concerns, acceptance = accepted(*concerns), verdict_override: OVERRIDE)
    disposition('Merge').merge('reason' => 'Maintainer reviewed the Simplify/reframe verdict and chose to ship as-is.',
                               'next_action' => nil,
                               'verdict_override' => verdict_override,
                               'accepted_concerns' => acceptance)
  end

  def assert_override_ready(github, concern)
    body = github.bodies.first.first
    ['## Recommendation: Merge', '**Reviewer verdict:** Simplify/reframe.',
     '**Verdict override recorded by the maintainer:**', "- Simplify/reframe — Decision: #{OVERRIDE}",
     "- #{concern} — Decision:", 'Squash commit message'].each { |text| assert_includes body, text }
    evidence = Shaka::PostImplementationEvidence.new(github)
    assert_equal %w[ready Merge low],
                 [evidence.call('a' * 40)['basis'], evidence.recommendation('a' * 40), evidence.risk('a' * 40)]
  end

  def test_merge_overrides_simplify_reframe_when_verdict_override_and_all_concerns_are_recorded
    with_result do |result, path|
      verification(result, 'Simplify/reframe', [CONCERN])
      result['disposition'] = override_disposition([CONCERN])
      github, status = publish(result, path)

      assert_equal 0, status
      assert_override_ready(github, CONCERN)
      assert_equal 'low', Shaka::PostImplementationEvidence.new(github).published_risk('a' * 40)['rating']
    end
  end

  def test_merge_overrides_simplify_reframe_without_concerns
    with_result do |result, path|
      verification(result, 'Simplify/reframe', [])
      result['disposition'] = override_disposition([], [])
      github, status = publish(result, path)

      assert_equal 0, status
      assert_equal 'ready', Shaka::PostImplementationEvidence.new(github).call('a' * 40)['basis']
      refute_includes github.bodies.first.first, 'Concerns recorded as accepted'
    end
  end

  def test_verdict_override_does_not_excuse_unaccepted_concerns
    with_result do |result, path|
      verification(result, 'Simplify/reframe', ['Too costly.', 'Missing test.'])
      result['disposition'] = override_disposition(['Too costly.'])
      github, status = publish(result, path)

      assert_equal 1, status
      assert_empty github.bodies
    end
  end

  def assert_override_refused(conclusion, recommendation, decision)
    with_result do |result, path|
      verification(result, conclusion, [])
      result['disposition'] = disposition(recommendation).merge('verdict_override' => decision)
      github, status = publish(result, path)

      assert_equal 1, status, [conclusion, recommendation, decision].inspect
      assert_empty github.bodies
    end
  end

  def test_verdict_override_is_refused_when_malformed_or_used_outside_simplify_reframe_merge
    cases = [['Simplify/reframe', 'Merge', ' '], ['Simplify/reframe', 'Merge', "Ok.\n<!--"],
             ['Simplify/reframe', 'Merge', 'Ok. <tag>'], ['Simplify/reframe', 'Merge', 'Ok. ```'],
             ['Do not merge', 'Merge', OVERRIDE], ['Proceed', 'Merge', OVERRIDE],
             ['Simplify/reframe', Shaka::PostImplementationReport::AWAITING_DECISION, OVERRIDE],
             ['Simplify/reframe', 'Revise before merge', OVERRIDE]]
    cases.each { |conclusion, recommendation, decision| assert_override_refused(conclusion, recommendation, decision) }
  end

  def publish_awaiting_simplify(result, path)
    verification(result, 'Simplify/reframe', [CONCERN])
    result['disposition'] = disposition(Shaka::PostImplementationReport::AWAITING_DECISION)
    github, status = publish(result, path)
    assert_equal 0, status
    assert_includes github.description_body, Shaka::MergeWarningRegion::AWAITING.first
    github
  end

  def assert_override_cleared(github, head, outcome)
    assert_equal [0, 'cleared', false],
                 [outcome[1], JSON.parse(outcome[2]).dig('merge_safeguard', 'state'), github.snapshot['isDraft']]
    refute_includes github.description_body, Shaka::MergeWarningRegion::OPEN
    assert_equal 'low', Shaka::PostImplementationEvidence.new(github).published_risk(head)['rating']
    pull = { 'body' => github.description_body, 'head' => { 'sha' => head }, 'merged' => false }
    assert_nil Shaka::CheckpointRecommendation.require_decisions!({ 'decisions' => [] }, pull, 'example/test')
  end

  def test_simplify_reframe_awaiting_to_override_clears_banner_marks_ready_and_preserves_risk
    with_result do |result, path|
      github = publish_awaiting_simplify(result, path)
      result['disposition'] = override_disposition([CONCERN])
      assert_override_cleared(github, result['head'], publish(result, path, github:))
    end
  end

  def test_crlf_waiting_banner_with_open_decisions_clears_on_simplify_override
    with_result do |result, path|
      github = publish_awaiting_simplify(result, path)
      open_body = github.description_body.sub('Feature summary', "#{Shaka::PublicationSections::MARKER}\n- Keep?")
      github.instance_variable_set(:@description_body, open_body.gsub("\n", "\r\n"))
      result['disposition'] = override_disposition([CONCERN])

      assert_override_cleared(github, result['head'], publish(result, path, github:))
      assert_raises(Shaka::Error) { Shaka::MergeDescriptionGate.verify!(github.description_body) }
    end
  end
end
