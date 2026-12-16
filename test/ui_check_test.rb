# frozen_string_literal: true

require_relative 'test_helper'
require 'tmpdir'
require 'shaka/ui_check'

module UiCheckFixture
  HEAD = 'a' * 40
  OLD = 'b' * 40
  IDENTITY = { 'agent' => 'Claude Code', 'provider' => 'Anthropic', 'model' => 'observed-model', 'effort' => 'high' }
             .freeze
  BYLINE = "🤖 Claude Code · Anthropic · observed-model · high\n\n"

  def asset(name) = "https://github.com/user-attachments/assets/#{name}"
  def committed(name) = "https://github.com/example/test/blob/#{'d' * 40}/ui-check/#{name}?raw=true"
  module_function :asset, :committed

  # Stands in for GitHub and gh: posting rewrites referenced files to uploads, or to committed files when
  # `upload` is :committed, and appends the rest.
  class GitHub < Shaka::GitHub
    attr_reader :comments, :posts
    attr_accessor :head, :upload

    def initialize(comments)
      super('example/test', '1')
      @comments = comments
      @posts = []
      @head = HEAD
      @upload = true
    end

    def snapshot = { 'state' => 'OPEN', 'headRefOid' => head }
    def viewer_login = 'ada'
    def issue_comments = comments.map(&:dup)

    def verify_rendering(body, **)
      text = body.gsub(/^```[^\n]*\n.*?(?:^```[ \t]*(?:\n|\z)|\z)/m) do |block|
        "<pre><code>#{CGI.escapeHTML(block)}</code></pre>"
      end
      text.gsub(/!\[((?:\\.|[^\]\\])*)\]\(([^\s)]+)\)/) do
        %(<img src="#{Regexp.last_match(2)}" alt="#{Regexp.last_match(1)}">)
      end
    end

    def post_comment(body, attachments: [])
      @posts << body
      attachments.each_with_index { |attachment, index| body = attach(body, attachment.split('#', 2).first, index) }
      comments << UiCheckFixture.row(comments.map { |comment| comment['id'] }.max.to_i + 1, body)
    end

    def attach(body, path, index)
      url = { true => UiCheckFixture.asset("new-#{index}"),
              committed: UiCheckFixture.committed("#{index}-capture.png") }.fetch(upload, path)
      targets = ["](<#{path}>)", *("](#{path})" unless path.match?(/[\s()]/))]
      matched = targets.select { |ref| body.include?(ref) }
      matched.any? ? matched.reduce(body) { |text, ref| text.gsub(ref, "](#{url})") } : "#{body}\n![](#{url})\n"
    end

    def api(path, method: 'GET', fields: {})
      row = comments.find { |comment| comment['id'] == path.split('/').last.to_i } || raise(Shaka::Error, 'Not Found')
      row['body'] = fields.fetch(:body) if method == 'PATCH'
      row.dup
    end
  end

  def self.row(id, body, login: 'ada')
    { 'id' => id, 'created_at' => format('2026-10-11T00:00:%02dZ', id), 'user' => { 'login' => login },
      'issue_url' => 'https://api.github.com/repos/example/test/issues/1', 'body' => body,
      'html_url' => "https://github.com/example/test/pull/1#issuecomment-#{id}" }
  end

  def earlier_check(id, *assets, login: 'ada', gap: "\n")
    images = assets.map { |name| "![View](#{asset(name)})" }.join(gap)
    marker = "<!-- shaka:ui-check-#{OLD}-0000000#{id} -->"
    UiCheckFixture.row(id, "#{BYLINE}#{marker}\n# Verification\n\n#{images}\n", login:)
  end

  # Optional content keys (captures, retire, earlier) pass through as given.
  def publish(github, body:, nonce: 'feedf00d', **optional)
    content = { 'identity' => IDENTITY, 'body' => body }.merge(optional.transform_keys(&:to_s))
    Shaka::UiCheck::Publisher.new(github, nonce:).call(head: HEAD, content:)
  end

  def legacy_check(id, name, login: 'ada')
    UiCheckFixture.row(id, "#{BYLINE}**UI check at bbbbbbb**\n\n![View](#{asset(name)})\n", login:)
  end

  def carried(github) = github.comments.last['body'][%r{<!-- shaka:ui-history -->.*<!-- /shaka:ui-history -->}m].to_s

  # Posts a check, then moves it to a second head with one more uploaded capture.
  def second_check(github, note, name)
    publish(github, body: note, nonce: '11111111')
    github.comments.last['body'] = github.comments.last['body'].sub(HEAD, 'c' * 40)
    github.comments.last['body'] += "\n![#{name.capitalize}](#{asset(name)})\n"
  end

  def with_capture
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'after.png')
      File.write(path, 'png')
      yield path
    end
  end

  def with_files(*names)
    Dir.mktmpdir do |dir|
      paths = names.map do |name|
        File.join(dir, name).tap do |path|
          FileUtils.mkdir_p(File.dirname(path))
          File.write(path, 'data')
        end
      end
      yield(*paths)
    end
  end
end

class UiCheckPublisherTest < Minitest::Test
  include UiCheckFixture

  def assert_posted(body)
    assert body.start_with?("#{BYLINE}<!-- shaka:ui-check-#{HEAD}-feedf00d -->\n# Verification for [`aaaaaaa`]")
    assert_includes body, asset('new-0')
  end

  def test_new_check_carries_its_marker_heading_and_upload_then_folds_earlier_own_checks
    github = GitHub.new([earlier_check(1, 'home')])
    with_capture do |path|
      result = publish(github, body: "Home unchanged: ![Home](#{asset('home')})\n\n![After](#{path})",
                               captures: ["#{path}#After"])

      assert_posted(github.comments.last['body'])
      assert_equal [1], result['collapsed']
      assert_includes github.comments.first['body'], Shaka::EvidenceHistory::MARKER
    end
  end

  def test_captures_committed_for_an_app_token_confirm_and_fold_like_uploads
    github = GitHub.new([earlier_check(1, 'home')])
    github.upload = :committed
    with_capture do |path|
      result = publish(github, body: "![After](#{path})", captures: ["#{path}#After"])

      assert_includes github.comments.last['body'], "![After](#{committed('0-capture.png')})"
      assert_equal [1], result['collapsed']
    end
  end

  def test_naming_another_writers_comment_refuses_before_posting
    github = GitHub.new([legacy_check(1, 'examples', login: 'someone-else')])
    error = assert_raises(Shaka::Error) { publish(github, body: 'Checked.', earlier: [1]) }

    assert_includes error.message, 'not this account'
    assert_empty github.posts
  end

  def test_a_moved_head_or_unreadable_capture_refuses_before_posting
    github = GitHub.new([])
    github.head = OLD
    assert_raises(Shaka::Error) { publish(github, body: 'Checked.') }
    github.head = HEAD
    assert_raises(Shaka::Error) { publish(github, body: 'Checked.', captures: ['/missing/after.png#After']) }
    assert_empty github.posts
  end

  def test_a_capture_that_did_not_upload_is_reported_and_nothing_is_folded
    github = GitHub.new([earlier_check(1, 'home')])
    github.upload = false
    with_capture do |path|
      error = assert_raises(Shaka::Error) do
        publish(github, body: "![Home](#{asset('home')})\n\n![After](#{path})", captures: ["#{path}#After"])
      end

      assert_includes error.message, 'missing captures'
      refute_includes github.comments.first['body'], Shaka::EvidenceHistory::MARKER
    end
  end
end

class UiCheckComparisonTest < Minitest::Test
  include UiCheckFixture

  def test_originals_render_in_collapsed_details_below_lead_comparison_and_keep_recordings
    github = GitHub.new([])
    with_files('comparison.png', 'flow.mp4', 'before.png', 'after.png') do |lead, video, before, after|
      publish(github, body: 'Verified desktop.', captures: ["#{lead}#Desktop before and after", video],
                      originals: ["#{before}#Before desktop", "#{after}#After desktop"])
      posted = github.comments.last['body']
      lead_part, details = posted.split("<details>\n<summary>Original captures</summary>", 2)
      assert_includes lead_part, "![Desktop before and after](#{asset('new-0')})"
      assert_includes details, "![Before desktop](#{asset('new-2')})\n\n![After desktop](#{asset('new-3')})"
      assert_includes posted, asset('new-1')
    end
  end

  def test_separate_new_screen_captures_remain_allowed_without_originals
    github = GitHub.new([])
    with_files('before-payment.png', 'after-payment.png') do |first, second|
      publish(github, body: 'Verified new checkout flow.', captures: ["#{first}#Review order", "#{second}#Confirmed"])
      assert_equal 1, github.posts.length
    end
  end

  def test_originals_refuse_missing_or_recording_only_leads_duplicates_and_overlap
    github = GitHub.new([])
    with_files('lead.png', 'before.png', 'flow.mp4') do |lead, img, video|
      assert_raises(Shaka::Error) { publish(github, body: 'Checked.', originals: ["#{img}#Raw"]) }
      assert_raises(Shaka::Error) { publish(github, body: 'Checked.', captures: [video], originals: ["#{img}#Raw"]) }
      assert_raises(Shaka::Error) { publish(github, body: 'Checked.', captures: ["#{lead}#L"], originals: [video]) }
      assert_raises(Shaka::Error) { publish(github, body: 'Checked.', captures: ["#{lead}#L"], originals: ["#{img}#A", "#{img}#B"]) }
      assert_raises(Shaka::Error) { publish(github, body: 'Checked.', captures: ["#{lead}#A", "#{lead}#B"], originals: ["#{img}#R"]) }
      assert_raises(Shaka::Error) { publish(github, body: 'Checked.', captures: ["#{img}#L"], originals: ["#{img}#R"]) }
      assert_empty github.posts
    end
  end

  def test_originals_refuse_inline_capture_or_original_body_placement
    github = GitHub.new([])
    with_files('lead.png', 'before.png') do |lead, img|
      ["![Lead](#{lead})", "<details><summary>L</summary>\n\n![Lead](#{lead})\n\n</details>",
       "![Raw](#{img})"].each do |placed|
        err = assert_raises(Shaka::Error) { publish(github, body: placed, captures: ["#{lead}#L"], originals: ["#{img}#R"]) }
        assert_includes err.message, 'leave captures and originals out of body'
      end
      assert_empty github.posts
    end
  end

  def test_originals_refuse_unclosed_fence_even_with_earlier_matching_summary
    with_files('comparison.png', 'before.png', 'after.png') do |lead, before, after|
      dupe = "<details>\n<summary>Original captures</summary>\n\n![A](a.png)\n\n![B](b.png)\n\n</details>\n\n```\nopen"
      ["Checked.\n\n```text\nunclosed log", "<details><summary>Log</summary>\n\nUnclosed", dupe].each do |bad|
        gh = GitHub.new([earlier_check(1, 'home')])
        err = assert_raises(Shaka::Error) { publish(gh, body: bad, captures: ["#{lead}#L"], originals: ["#{before}#B", "#{after}#A"]) }
        assert_includes err.message, 'originals disclosure'
        assert_empty gh.posts
        refute_includes gh.comments.first['body'], Shaka::EvidenceHistory::MARKER
      end
    end
  end

  def test_originals_and_leads_allow_spaced_paths_and_bracket_paren_alt_text
    with_files('dir with spaces/lead shot.png', 'dir with spaces/before view.png') do |lead, before|
      gh = GitHub.new([])
      publish(gh, body: 'Checked.', captures: ["#{lead}#Lead [v2](live)"], originals: ["#{before}#Raw [Promo](draft)"])
      posted = gh.comments.last['body']
      assert_operator posted.index("![Lead \\[v2\\](live)](#{asset('new-0')})"), :<, posted.index('<details>')
      assert_includes posted[posted.index('<details>')..], "![Raw \\[Promo\\](draft)](#{asset('new-1')})"
    end
  end
end

class UiCheckOriginalsGuardTest < Minitest::Test
  include UiCheckFixture

  def assert_refused_without_fold(captures:, originals:, body: 'Checked.')
    gh = GitHub.new([earlier_check(1, 'home')])
    err = assert_raises(Shaka::Error) { publish(gh, body:, captures:, originals:) }
    assert_empty gh.posts
    refute_includes gh.comments.first['body'], Shaka::EvidenceHistory::MARKER
    err
  end

  def test_originals_refuse_symlink_and_hard_link_aliases
    with_files('before.png', 'lead.png') do |orig, lead|
      File.symlink(orig, sym = File.join(File.dirname(orig), 'before-sym.png'))
      File.link(orig, hard = File.join(File.dirname(orig), 'before-hard.png'))
      [[[sym], [orig]], [[hard], [orig]], [[lead], [orig, sym]], [[lead, hard], [orig]]].each do |caps, origs|
        assert_refused_without_fold(captures: caps, originals: origs)
      end
    end
  end

  def test_originals_refuse_directory_symlink_parent_alias
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(sub = File.join(dir, 'real', 'sub'))
      File.write(File.join(dir, 'raw.png'), 'outer')
      File.write(real = File.join(dir, 'real', 'raw.png'), 'real')
      File.symlink(sub, link = File.join(dir, 'link'))
      assert_refused_without_fold(captures: ["#{link}/../raw.png#Lead"], originals: ["#{real}#Before"])
    end
  end

  def test_originals_refuse_embedded_reference_collision_paths_and_alt_text
    with_files('lead.png', 'before.png', 'after](before.png).png') do |lead, _before, _nested|
      Dir.chdir(File.dirname(lead)) do
        [['lead.png#L', ['before.png#B', 'after](before.png).png#A']],
         ['lead.png#Compare [raw](before.png)', ['before.png#B']]].each do |cap, origs|
          err = assert_refused_without_fold(captures: [cap], originals: origs)
          assert_includes err.message, 'embed another attachment reference'
        end
      end
    end
  end

  def test_originals_refuse_attachment_reference_in_publisher_note_before_real_upload
    with_files('lead.png', 'before.png') do |lead, before|
      calls = []
      err = assert_raises(Shaka::Error) do
        publish(real_adapter_github(calls), body: 'OK.', captures: ["#{lead}#L"], originals: ["#{before}#B"],
                                            publisher_note: "![Raw](#{before})")
      end
      assert_includes err.message, 'leave captures and originals out of body'
      assert_empty calls
    end
  end

  def test_originals_refuse_attachment_reference_in_carried_history
    with_files('lead.png', 'before.png') do |lead, before|
      old = earlier_check(1, 'home')
      old['body'] = "#{old['body']}![Raw](#{before})\n"
      gh = GitHub.new([old])
      err = assert_raises(Shaka::Error) { publish(gh, body: 'OK.', captures: ["#{lead}#L"], originals: ["#{before}#B"]) }
      assert_includes err.message, 'leave captures and originals out of body'
      assert_empty gh.posts
      refute_includes gh.comments.first['body'], Shaka::EvidenceHistory::MARKER
    end
  end

  def test_originals_with_installation_token_stop_at_app_refusal_with_no_uploads_or_git_writes
    with_files('lead.png', 'before.png') do |lead, before|
      calls = []
      err = assert_raises(Shaka::Error) do
        publish(app_token_github(calls), body: 'OK.', captures: ["#{lead}#L"], originals: ["#{before}#B"])
      end
      assert_includes err.message, 'GitHub App installation token'
      assert_includes err.message, 'shaka-app[bot]'
      assert(calls.none? { |argv| argv[0, 3] == %w[gh pr comment] || argv.any? { |a| a.include?('/git/') } })
    end
  end

  def app_token_github(calls)
    runner = lambda do |argv, stdin_data: nil|
      calls << argv
      app_token_response(argv, stdin_data)
    end
    Shaka::GitHub.new('example/test', '1', runner:)
  end

  def app_token_response(argv, stdin_data)
    ok = Struct.new(:exitstatus).new(0)
    return [snapshot_json, '', ok] if argv[2] == 'graphql' && stdin_data.to_s.include?('pullRequest')
    return ['', 'gh: Resource not accessible by integration (HTTP 403)', Struct.new(:exitstatus).new(1)] if
      argv[2] == 'user'
    return ['{}', '', ok] if argv[2].to_s.start_with?('installation/repositories')

    [JSON.generate('data' => { 'viewer' => { 'login' => 'shaka-app[bot]' } }), '', ok]
  end

  def snapshot_json
    JSON.generate('data' => { 'repository' => { 'pullRequest' => { 'state' => 'OPEN',
                                                                   'headRefOid' => UiCheckFixture::HEAD } } })
  end

  def real_adapter_github(calls)
    runner = lambda do |argv, **|
      calls << argv
      ['', '', Struct.new(:exitstatus).new(0)]
    end
    gh = Shaka::GitHub.new('example/test', '1', runner:)
    gh.define_singleton_method(:snapshot) { { 'state' => 'OPEN', 'headRefOid' => UiCheckFixture::HEAD } }
    gh.define_singleton_method(:viewer_login) { 'ada' }
    gh.define_singleton_method(:issue_comments) { [] }
    gh
  end
end

class UiCheckOriginalsReadbackTest < Minitest::Test
  include UiCheckFixture

  def assert_misplaced_without_fold(handler, captures:, originals:, body: 'OK.')
    gh = GitHub.new([earlier_check(1, 'home')])
    gh.define_singleton_method(:attach, &handler)
    err = assert_raises(Shaka::Error) { publish(gh, body:, captures:, originals:) }
    assert_includes err.message, 'misplaced lead or original captures'
    assert_unfolded_and_previous_linked(gh)
  end

  def assert_unfolded_and_previous_linked(github)
    refute_includes github.comments.first['body'], Shaka::EvidenceHistory::MARKER
    refute_match Shaka::UiCheck::Publisher::MARKER, github.comments.last['body']
    assert_equal github.comments.first['html_url'], Shaka::UiCheck::Link.resolve({}, github)['ui_check']
  end

  def test_originals_accept_history_marker_in_publisher_note
    with_files('lead.png', 'before.png') do |lead, before|
      gh = GitHub.new([earlier_check(1, 'home')])
      res = publish(gh, body: 'OK.', captures: ["#{lead}#L"], originals: ["#{before}#B"],
                        publisher_note: 'Quotes <!-- shaka:ui-history --> safely.')
      assert_equal [1], res['collapsed']
      assert_equal gh.comments.last['html_url'], Shaka::UiCheck::Link.resolve({}, gh)['ui_check']
    end
  end

  def github_with_post_rewrite(comments, transform)
    gh = GitHub.new(comments)
    orig_post = gh.method(:post_comment)
    gh.define_singleton_method(:post_comment) do |body, attachments: []|
      orig_post.call(body, attachments:)
      self.comments.last['body'] = transform.call(self.comments.last['body'])
    end
    gh
  end

  def test_originals_refuse_misplaced_upload_before_folding
    with_files('lead.png', 'before.png', 'after.png') do |lead, before, after|
      handler = ->(b, p, i) { "#{b.sub("](#{p})", '](removed)')}\n![](#{UiCheckFixture.asset("u-#{i}")})\n" }
      assert_misplaced_without_fold(handler, captures: ["#{lead}#L"], originals: ["#{before}#B", "#{after}#A"])
    end
  end

  def test_originals_refuse_swapped_upload_before_folding
    with_files('lead.png', 'before.png') do |lead, before|
      handler = lambda do |body, path, index|
        url = UiCheckFixture.asset("u-#{index}")
        path == lead ? body.sub("![L](#{path})", "![B](#{url})") : body.sub("![B](#{path})", "![L](#{url})")
      end
      assert_misplaced_without_fold(handler, captures: ["#{lead}#L"], originals: ["#{before}#B"])
    end
  end

  def test_originals_refuse_reused_note_url_in_generated_slot_before_folding
    with_files('lead.png', 'before.png') do |lead, before|
      existing = asset('note-img')
      handler = lambda do |b, p, i|
        url = UiCheckFixture.asset("u-#{i}")
        p == lead ? "#{b.sub("](#{p})", "](#{existing})")}\n![](#{url})\n" : b.sub("](#{p})", "](#{url})")
      end
      assert_misplaced_without_fold(handler, body: "See ![N](#{existing}).",
                                             captures: ["#{lead}#L"], originals: ["#{before}#B"])
    end
  end

  def test_originals_refuse_repeated_original_outside_disclosure_before_folding
    with_files('lead.png', 'before.png') do |lead, before|
      handler = lambda do |body, path, index|
        url = UiCheckFixture.asset("u-#{index}")
        linked = body.sub("](#{path})", "](#{url})")
        path == before ? "#{linked}\n![B](#{url})\n" : linked
      end
      assert_misplaced_without_fold(handler, captures: ["#{lead}#L"], originals: ["#{before}#B"])
    end
  end

  def test_originals_accept_note_with_matching_summary_and_existing_url
    with_files('lead.png', 'before.png') do |lead, before|
      note = "See ![N](#{asset('note-img')}).\n\n<details>\n<summary>Original captures</summary>\n\nNote\n\n</details>"
      gh = GitHub.new([earlier_check(1, 'home')])
      assert_equal [1], publish(gh, body: note, captures: ["#{lead}#L"], originals: ["#{before}#B"])['collapsed']
    end
  end

  def test_originals_accept_github_null_escape_in_both_stored_spellings
    with_files('lead.png', 'before.png') do |lead, before|
      [->(b) { Shaka::Publishing.as_stored(b) }, ->(b) { b }].each do |transform|
        gh = github_with_post_rewrite([earlier_check(1, 'home')], transform)
        res = publish(gh, body: 'Handles \\u0000 escapes.', captures: ["#{lead}#L"], originals: ["#{before}#B"])
        assert_equal [1], res['collapsed']
      end
    end
  end

  def test_originals_accept_crlf_readback
    with_files('lead.png', 'before.png') do |lead, before|
      gh = github_with_post_rewrite([], ->(b) { b.gsub("\n", "\r\n") })
      assert_equal 1, publish(gh, body: 'OK.', captures: ["#{lead}#L"], originals: ["#{before}#B"])['id']
    end
  end
end

class UiCheckEditedHeaderTest < Minitest::Test
  include UiCheckFixture

  def test_edited_base_check_with_extra_blank_lines_remains_linked_and_carried
    edited = earlier_check(1, 'home')
    edited['body'] = edited['body'].sub("\n\n<!-- shaka:ui-check-", "\n\n\n<!-- shaka:ui-check-")
    assert_edited_active_linked_and_carried(GitHub.new([edited]), edited['html_url'])
  end

  def test_edited_check_without_blank_line_or_reformatted_note_stays_linked_and_carried
    [["_Posted for review._\n\n", "_Posted for review._\n"],
     ['_Posted for review._', '*Posted for review.*']].each do |from, to|
      gh = GitHub.new([])
      publish(gh, body: "![Home](#{asset('home')})", publisher_note: 'Posted for review.', nonce: '11111111')
      gh.comments.first['body'] = gh.comments.first['body'].sub(from, to)
      assert_edited_active_linked_and_carried(gh, gh.comments.first['html_url'])
    end
  end

  def test_edited_pending_comment_with_reformatted_note_stays_refused_in_earlier
    [["_For review._\n\n", "_For review._\n"], ['_For review._', '*For review.*']].each do |from, to|
      assert_edited_pending_refused(from, to)
    end
  end

  def assert_edited_pending_refused(from, to)
    with_files('lead.png', 'before.png') do |lead, before|
      github = pending_with_note(lead, before)
      pending = github.comments.last
      pending['body'] = pending['body'].sub(from, to)
      assert_pending_refused_in_earlier(github, pending['id'])
    end
  end

  def assert_pending_refused_in_earlier(github, pending_id)
    assert_equal github.comments.first['html_url'], Shaka::UiCheck::Link.resolve({}, github)['ui_check']
    err = assert_raises(Shaka::Error) { publish(github, body: 'Retry.', earlier: [pending_id]) }
    assert_includes err.message, 'pending and unconfirmed'
    assert_equal 1, github.posts.length
  end

  def assert_edited_active_linked_and_carried(github, expected_url)
    with_files('lead.png', 'before.png') do |lead, before|
      assert_equal expected_url, Shaka::UiCheck::Link.resolve({}, github)['ui_check']
      res = publish(github, body: 'Fresh.', captures: ["#{lead}#L"], originals: ["#{before}#B"])
      assert_equal [1], res['collapsed']
      assert_includes carried(github), asset('home')
    end
  end

  def pending_with_note(lead, before)
    github = GitHub.new([earlier_check(1, 'home')])
    github.define_singleton_method(:attach) do |body, path, idx|
      path == before ? body : body.sub("](#{path})", "](#{UiCheckFixture.asset("u-#{idx}")})")
    end
    assert_raises(Shaka::Error) do
      publish(github, body: 'OK.', publisher_note: 'For review.', captures: ["#{lead}#L"], originals: ["#{before}#B"])
    end
    github
  end
end

class UiCheckPromotionIntegrityTest < Minitest::Test
  include UiCheckFixture

  def test_altered_promotion_body_reverts_to_pending_without_folding_or_relinking
    [true, false].each { |has_prior| assert_altered_promotion_reverted(has_prior:) }
  end

  def test_failed_promotion_patch_after_persist_reverts_via_readback
    with_files('lead.png', 'before.png') do |lead, before|
      gh = github_raising_after_persist([earlier_check(1, 'home')])
      err = assert_raises(Shaka::Error) { publish(gh, body: 'OK.', captures: ["#{lead}#L"], originals: ["#{before}#B"]) }
      assert_includes err.message, 'reverted to pending'
      assert_reverted_pending(gh, has_prior: true)
    end
  end

  def github_raising_after_persist(comments)
    gh = GitHub.new(comments)
    first_patch = true
    gh.define_singleton_method(:api) do |path, method: 'GET', fields: {}|
      row = self.comments.find { |c| c['id'] == path.split('/').last.to_i }
      return row.dup if method == 'GET'

      row['body'] = fields.fetch(:body)
      first_patch ? (first_patch = false) || raise(Shaka::Error, 'timeout after write') : row.dup
    end
    gh
  end

  def test_readback_dropping_carried_history_refuses_promotion_and_fold
    with_files('lead.png', 'before.png', 'demo.mp4') do |lead, before, video|
      gh = github_dropping_history([earlier_check(1, 'home')])
      assert_raises(Shaka::Error) { publish(gh, body: 'OK.', captures: ["#{lead}#L"], originals: ["#{before}#B"]) }
      assert_reverted_pending(gh, has_prior: true)
      assert_intact_history_with_recording_folds(lead, before, video)
    end
  end

  def assert_intact_history_with_recording_folds(lead, before, video)
    ok = GitHub.new([earlier_check(1, 'home')])
    res = publish(ok, body: 'OK.', captures: ["#{lead}#L", video], originals: ["#{before}#B"])
    assert_equal [1], res['collapsed']
    assert_includes carried(ok), asset('home')
  end

  def github_dropping_history(comments)
    gh = GitHub.new(comments)
    gh.define_singleton_method(:post_comment) do |body, attachments: []|
      super(body, attachments:)
      self.comments.last['body'] = self.comments.last['body'].sub(/<!-- shaka:ui-history -->.*\z/m, '')
    end
    gh
  end

  def assert_altered_promotion_reverted(has_prior:)
    with_files('lead.png', 'before.png') do |lead, before|
      github = github_altering_promotion(has_prior ? [earlier_check(1, 'home')] : [])
      assert_raises(Shaka::Error) { publish(github, body: 'OK.', captures: ["#{lead}#L"], originals: ["#{before}#B"]) }
      assert_reverted_pending(github, has_prior:)
    end
  end

  def github_altering_promotion(comments)
    github = GitHub.new(comments)
    github.define_singleton_method(:api) do |_path, method: 'GET', fields: {}|
      row = self.comments.last
      return row.dup if method == 'GET'

      row['body'] = fields.fetch(:body).sub('<details>', '')
      row.dup
    end
    github
  end

  def assert_reverted_pending(github, has_prior:)
    link = Shaka::UiCheck::Link.resolve({}, github)['ui_check']
    has_prior ? assert_prior_intact(github, link) : assert_nil(link)
    err = assert_raises(Shaka::Error) { publish(github, body: 'Retry.', earlier: [github.comments.last['id']]) }
    assert_includes err.message, 'pending and unconfirmed'
  end

  def assert_prior_intact(github, link)
    assert_equal github.comments.first['html_url'], link
    refute_includes github.comments.first['body'], Shaka::EvidenceHistory::MARKER
  end
end

class UiCheckPromotionRecoveryTest < Minitest::Test
  include UiCheckFixture

  def test_failed_rollback_warns_that_comment_may_still_be_active
    with_files('lead.png', 'before.png') do |lead, before|
      gh = github_failing_rollback([earlier_check(1, 'home')])
      err = assert_raises(Shaka::Error) { publish(gh, body: 'OK.', captures: ["#{lead}#L"], originals: ["#{before}#B"]) }
      assert_includes err.message, 'may still be active'
      refute_includes gh.comments.first['body'], Shaka::EvidenceHistory::MARKER
    end
  end

  def test_intervening_edit_survives_failed_promotion_rollback
    with_files('lead.png', 'before.png') do |lead, before|
      gh = github_interleaving_edit([earlier_check(1, 'home')])
      err = assert_raises(Shaka::Error) { publish(gh, body: 'OK.', captures: ["#{lead}#L"], originals: ["#{before}#B"]) }
      assert_includes err.message, 'rollback to pending was not confirmed'
      assert_equal 'Human edit preserved.', gh.comments.last['body']
      refute_includes gh.comments.first['body'], Shaka::EvidenceHistory::MARKER
    end
  end

  def github_interleaving_edit(comments)
    gh = GitHub.new(comments)
    gh.define_singleton_method(:api) do |_path, method: 'GET', fields: {}|
      row = self.comments.last
      return (row['body'] = 'Human edit preserved.') && row.dup if method == 'GET'

      row['body'] = fields.fetch(:body).sub('<details>', '')
      row.dup
    end
    gh
  end

  def github_failing_rollback(comments)
    gh = GitHub.new(comments)
    patches = 0
    gh.define_singleton_method(:api) do |_path, method: 'GET', fields: {}|
      row = self.comments.last
      return row.dup if method == 'GET'
      raise Shaka::Error, 'rollback 500' if (patches += 1) > 1

      row['body'] = fields.fetch(:body).sub('<details>', '')
      row.dup
    end
    gh
  end
end

class UiCheckOriginalsPathTest < Minitest::Test
  include UiCheckFixture

  def test_originals_wrap_spaced_and_parenthesized_paths_and_reject_equivalent_body_paths
    with_files('lead view.png', 'before original.png', 'after (1).png') do |lead, before, after|
      gh = GitHub.new([])
      publish(gh, body: 'Checked.', captures: ["#{lead}#Lead"], originals: ["#{before}#Before", "#{after}#After"])
      assert_includes gh.posts.last, "![Before](<#{before}>)"
      assert_includes gh.posts.last, "![After](<#{after}>)"
      assert_equivalent_paths_refused(lead, before)
    end
  end

  def assert_equivalent_paths_refused(lead, before)
    dir = File.dirname(before)
    File.symlink(before, link = File.join(dir, 'alias.png'))
    rel = "#{dir}/./#{File.basename(before)}"
    pct = before.gsub(' ', '%20')
    ["![B](<#{rel}>)", "![B](#{pct})", "![B](#{link})"].each do |snippet|
      gh = GitHub.new([])
      err = assert_raises(Shaka::Error) { publish(gh, body: snippet, captures: ["#{lead}#L"], originals: ["#{before}#B"]) }
      assert_includes err.message, 'leave captures and originals out'
      assert_empty gh.posts
    end
  end

  def test_mixed_utf8_percent_links_allow_unrelated_and_refuse_attached_originals
    with_files('lead.png', "caf\u00E9-\u2013.png") do |lead, before|
      gh = GitHub.new([])
      publish(gh, body: "See [doc](caf\u00E9-%E2%80%93.png) and [x](broken%FF.png).",
                  captures: ["#{lead}#Lead"], originals: ["#{before}#Before"])
      assert_equal 1, gh.posts.length
      assert_placement_refused(lead, before, File.join(File.dirname(before), "caf\u00E9-%E2%80%93.png"))
    end
  end

  def assert_placement_refused(lead, before, encoded_path)
    blocked = GitHub.new([])
    err = assert_raises(Shaka::Error) do
      publish(blocked, body: "![B](#{encoded_path})", captures: ["#{lead}#L"], originals: ["#{before}#B"])
    end
    assert_includes err.message, 'leave captures and originals out'
    assert_empty blocked.posts
  end
end

class UiCheckOriginalsPromotionTest < Minitest::Test
  include UiCheckFixture

  def drop_before_attach(before)
    ->(body, path, idx) { path == before ? body : body.sub("](#{path})", "](#{UiCheckFixture.asset("u-#{idx}")})") }
  end

  def run_dropped_original(comments, lead, before)
    gh = GitHub.new(comments)
    gh.define_singleton_method(:attach, &drop_before_attach(before))
    err = assert_raises(Shaka::Error) { publish(gh, body: 'OK.', captures: ["#{lead}#L"], originals: ["#{before}#B"]) }
    assert_includes err.message, 'missing captures'
    gh
  end

  def test_rejected_originals_without_earlier_check_leaves_screenshots_link_absent
    with_files('lead.png', 'before.png') do |lead, before|
      gh = GitHub.new([])
      mangle = ->(b, p, i) { "#{b.sub("](#{p})", '](x)')}\n![](#{UiCheckFixture.asset("u-#{i}")})\n" }
      gh.define_singleton_method(:attach, &mangle)
      assert_raises(Shaka::Error) { publish(gh, body: 'OK.', captures: ["#{lead}#L"], originals: ["#{before}#B"]) }
      assert_pending_not_linked(gh, has_prior: false)
    end
  end

  def test_unresolved_original_upload_preserves_prior_link_and_allows_retry
    with_files('lead.png', 'before.png') do |lead, before|
      gh = run_dropped_original([earlier_check(1, 'home')], lead, before)
      assert_pending_not_linked(gh, has_prior: true)
      gh.singleton_class.remove_method(:attach)
      res = publish(gh, body: 'Retry OK.', captures: ["#{lead}#L"], originals: ["#{before}#B"], nonce: '22222222')
      assert_equal [1], res['collapsed']
      assert_equal res['comment'], Shaka::UiCheck::Link.resolve({}, gh)['ui_check']
    end
  end

  def test_unresolved_original_upload_without_prior_check_leaves_screenshots_link_absent
    with_files('lead.png', 'before.png') do |lead, before|
      assert_pending_not_linked(run_dropped_original([], lead, before), has_prior: false)
    end
  end

  def test_failed_promotion_patch_leaves_pending_comment_unlinked_and_unfolded
    with_files('lead.png', 'before.png') do |lead, before|
      [true, false].each do |has_prior|
        gh = GitHub.new(has_prior ? [earlier_check(1, 'home')] : [])
        gh.define_singleton_method(:api) { |_path, **| raise Shaka::Error, 'PATCH 500' }
        err = assert_raises(Shaka::Error) { publish(gh, body: 'OK.', captures: ["#{lead}#L"], originals: ["#{before}#B"]) }
        assert_includes err.message, 'PATCH 500'
        assert_pending_not_linked(gh, has_prior:)
      end
    end
  end

  def test_failed_listing_after_post_leaves_pending_comment_unlinked_and_unfolded
    with_files('lead.png', 'before.png') do |lead, before|
      gh = GitHub.new([earlier_check(1, 'home')])
      calls = 0
      gh.define_singleton_method(:issue_comments) { (calls += 1) == 2 ? raise(Shaka::Error, '502') : comments.map(&:dup) }
      assert_raises(Shaka::Error) { publish(gh, body: 'OK.', captures: ["#{lead}#L"], originals: ["#{before}#B"]) }
      assert_pending_not_linked(gh, has_prior: true)
    end
  end

  def test_pending_comment_quoting_active_marker_stays_unlinked_and_refused_in_earlier
    with_files('lead.png', 'before.png') do |lead, before|
      quoted = "Quoted:\n\n```html\n<!-- shaka:ui-check-#{OLD}-00000001 -->\n```"
      [true, false].each do |has_prior|
        gh = GitHub.new(has_prior ? [earlier_check(1, 'home')] : [])
        gh.define_singleton_method(:attach, &drop_before_attach(before))
        assert_raises(Shaka::Error) { publish(gh, body: quoted, captures: ["#{lead}#L"], originals: ["#{before}#B"]) }
        assert_pending_not_linked(gh, has_prior:, allow_quoted_marker: true)
      end
    end
  end

  def test_pending_comment_id_cannot_be_named_in_earlier
    with_files('lead.png', 'before.png') do |lead, before|
      gh = run_dropped_original([earlier_check(1, 'home')], lead, before)
      err = assert_raises(Shaka::Error) { publish(gh, body: 'Retry.', earlier: [gh.comments.last['id']]) }
      assert_includes err.message, 'pending and unconfirmed'
      assert_equal 1, gh.posts.length
    end
  end

  def test_unconfirmed_promotion_response_raises_without_folding_or_relinking
    with_files('lead.png', 'before.png') do |lead, before|
      gh = GitHub.new([earlier_check(1, 'home')])
      gh.define_singleton_method(:api) { |_path, **| comments.last.dup }
      err = assert_raises(Shaka::Error) { publish(gh, body: 'OK.', captures: ["#{lead}#L"], originals: ["#{before}#B"]) }
      assert_includes err.message, 'did not confirm promotion'
      assert_pending_not_linked(gh, has_prior: true)
    end
  end

  def assert_pending_not_linked(github, has_prior:, allow_quoted_marker: false)
    body = github.comments.last['body']
    assert_match Shaka::UiCheck::Publisher::PENDING_MARKER, body
    refute_match Shaka::UiCheck::Publisher::MARKER, body unless allow_quoted_marker
    prior = github.comments.first
    refute_includes prior['body'], Shaka::EvidenceHistory::MARKER if has_prior
    link = Shaka::UiCheck::Link.resolve({}, github)['ui_check']
    has_prior ? assert_equal(prior['html_url'], link) : assert_nil(link)
  end
end

class UiCheckHistoryTest < Minitest::Test
  include UiCheckFixture

  def test_a_capture_left_out_is_carried_with_its_revision_source_and_text
    github = GitHub.new([earlier_check(1, 'home', 'examples')])
    result = publish(github, body: "Home unchanged: ![Home](#{asset('home')})")

    assert_includes carried(github), "Captured at [`bbbbbbb`](https://github.com/example/test/pull/1/commits/#{OLD}) " \
                                     '· [UI check](https://github.com/example/test/pull/1#issuecomment-1)'
    assert_includes carried(github), "![View](#{asset('examples')})"
    refute_includes carried(github), '# Verification'
    assert_equal [1], result['collapsed']
  end

  def test_carried_evidence_follows_the_new_note_in_a_collapsed_labeled_section
    github = GitHub.new([earlier_check(1, 'home', 'examples')])
    publish(github, body: 'Home changed.')
    posted = github.comments.last['body']

    assert_includes carried(github), "<details>\n<summary>Earlier evidence, not checked at this head</summary>"
    assert_operator posted.index('Home changed.'), :<, posted.index(carried(github))
  end

  def test_a_check_that_shows_or_retires_every_earlier_capture_carries_no_history
    github = GitHub.new([earlier_check(1, 'home', 'examples')])
    result = publish(github, body: "![Home](#{asset('home')})", retire: [asset('examples')])

    assert_empty carried(github)
    assert_equal [1], result['collapsed']
  end

  def test_a_retired_capture_stays_in_history_marked_replaced_at_the_new_head
    github = GitHub.new([earlier_check(1, 'home', 'examples', 'people')])
    publish(github, body: 'Examples redone below.', retire: [asset('examples')])
    carried = carried(github)

    assert_includes carried, "![View](#{asset('people')})"
    assert_includes carried, "\nReplaced at `aaaaaaa`: #{asset('examples')} <!-- shaka:ui-replaced -->\n"
  end

  def test_retiring_a_capture_no_open_check_shows_refuses
    github = GitHub.new([earlier_check(1, 'home')])
    error = assert_raises(Shaka::Error) do
      publish(github, body: "![Home](#{asset('home')})", retire: [asset('typo')])
    end

    assert_includes error.message, asset('typo')
    assert_empty github.posts
  end

  def test_a_third_check_keeps_each_carried_capture_under_the_revision_that_took_it
    github = GitHub.new([earlier_check(1, 'home')])
    second_check(github, 'Second head changes the examples page.', 'examples')
    publish(github, body: 'Third head changes the people page.', nonce: '22222222')
    carried = carried(github)

    assert_equal 1, carried.scan("![View](#{asset('home')})").length
    assert_match(/Captured at \[`bbbbbbb`\][^\n]*\n\n!\[View\]\(#{Regexp.escape(asset('home'))}\)/, carried)
    assert_match(/Captured at \[`ccccccc`\][^\n]*\n\nSecond head[^\n]*\n+!\[Examples\]/, carried)
    assert_equal 1, carried.scan('<details>').length
  end

  def test_folded_checks_and_other_writers_checks_are_neither_carried_nor_folded
    other = earlier_check(2, 'people', login: 'someone-else')
    github = GitHub.new([earlier_check(1, 'home'), other.dup])
    publish(github, body: "![Home](#{asset('home')})")
    result = publish(github, body: 'Every view is new.', retire: [asset('home')], nonce: '0badcafe')

    assert_equal [3], result['collapsed']
    assert_equal other, github.comments[1]
    refute_includes carried(github), asset('people')
  end

  def test_a_named_check_posted_before_the_command_is_carried_without_a_revision_and_folded
    github = GitHub.new([legacy_check(1, 'examples')])
    result = publish(github, body: 'Homepage only.', earlier: [1])
    carried = carried(github)

    assert_includes carried, 'From [an earlier UI check](https://github.com/example/test/pull/1#issuecomment-1), ' \
                             'revision not recorded'
    assert_includes carried, '**UI check at bbbbbbb**'
    assert_equal [1], result['collapsed']
  end

  def test_a_body_with_history_markers_or_too_long_to_carry_refuses_before_posting
    github = GitHub.new([earlier_check(1, 'home')])
    assert_raises(Shaka::Error) { publish(github, body: "Note\n<!-- shaka:ui-history -->") }
    error = assert_raises(Shaka::Error) { publish(github, body: 'x' * 65_500) }

    assert_includes error.message, 'retire every remaining capture'
    assert_empty github.posts
    refute_includes github.comments.first['body'], Shaka::EvidenceHistory::MARKER
  end

  def test_the_length_check_leaves_room_for_each_capture_gh_will_add
    github = GitHub.new([])
    with_capture do |path|
      assert_raises(Shaka::Error) { publish(github, body: 'x' * 65_200, captures: ["#{path}#After"] * 3) }
    end
    assert_empty github.posts
  end

  def test_an_unreferenced_capture_lands_after_the_collapsed_history
    github = GitHub.new([earlier_check(1, 'home')])
    with_capture do |path|
      publish(github, body: 'New view only.', captures: ["#{path}#After"])
      posted = github.comments.last['body']

      assert_operator posted.index('</details>'), :<, posted.index(asset('new-0'))
    end
  end
end

# A failed fold or a web edit leaves earlier history in a state the next check must handle.
class UiCheckHistoryRecoveryTest < Minitest::Test
  include UiCheckFixture

  def block(text)
    Shaka::UiCheck::History::Block.new(OLD, 'https://github.com/example/test/pull/1#issuecomment-1', text)
  end

  def views = %w[home examples people].map { |name| "![View](#{asset(name)})" }.join("\n")

  def check_with(block, id)
    body = Shaka::UiCheck::History.render([block], head: HEAD, commit_url: ->(sha) { sha })
    { revision: HEAD, source: "https://github.com/example/test/pull/1#issuecomment-#{id}", body: "Note.\n#{body}" }
  end

  def test_sibling_copies_with_different_replaced_marks_keep_every_mark
    marks = %w[examples people].map { |name| "Replaced at `ccccccc`: #{asset(name)} <!-- shaka:ui-replaced -->" }
    checks = marks.each_with_index.map { |mark, index| check_with(block("#{views}\n\n#{mark}"), index + 2) }
    text = Shaka::UiCheck::History.carry(checks, shown: [], retired: [], head: HEAD).first.text

    marks.each { |mark| assert_includes text, mark }
  end

  def test_sibling_copies_whose_text_differs_refuse
    checks = [check_with(block(views), 2), check_with(block("#{views}\n![View](#{asset('edited')})"), 3)]

    assert_raises(Shaka::Error) { Shaka::UiCheck::History.carry(checks, shown: [], retired: [], head: HEAD) }
  end

  def test_a_deleted_block_heading_refuses_instead_of_consuming_a_capture
    github = GitHub.new([earlier_check(1, 'home', 'examples', gap: "\n\n")])
    publish(github, body: 'Second head.', nonce: '11111111')
    github.comments.last['body'] = github.comments.last['body'].sub(/^#### Captured at [^\n]*\n\n/, '')

    assert_raises(Shaka::Error) { publish(github, body: "![Examples](#{asset('examples')})", nonce: '22222222') }
  end

  def test_prose_naming_the_history_marker_still_carries_across_generations
    github = GitHub.new([])
    publish(github, body: "Checked the `shaka:ui-history` label.\n![Home](#{asset('home')})", nonce: '11111111')
    publish(github, body: 'Second head.', nonce: '22222222')
    publish(github, body: 'Third head.', nonce: '33333333')

    assert_includes carried(github), 'Checked the `shaka:ui-history` label.'
  end

  def test_a_block_that_swallowed_its_neighbour_refuses_before_posting
    github = GitHub.new([earlier_check(1, 'home')])
    second_check(github, 'Second head.', 'examples')
    publish(github, body: 'Third head.', nonce: '22222222')
    github.comments.last['body'] = github.comments.last['body'].sub('<!-- /shaka:ui-history-from -->', '')

    assert_raises(Shaka::Error) { publish(github, body: 'Fourth head.', nonce: '33333333') }
    assert_equal 2, github.posts.length
  end

  def test_retrying_with_the_same_retire_list_after_a_failed_fold_keeps_one_mark
    first = earlier_check(1, 'home', 'examples')
    github = GitHub.new([first.dup])
    publish(github, body: 'Examples redone.', retire: [asset('examples')], nonce: '11111111')
    github.comments.first['body'] = first['body']
    publish(github, body: 'Examples redone.', retire: [asset('examples')], nonce: '22222222')

    assert_equal 1, carried(github).scan("Replaced at `aaaaaaa`: #{asset('examples')}").length
  end

  def test_history_from_a_web_edited_comment_still_parses
    github = GitHub.new([earlier_check(1, 'home')])
    second_check(github, 'Second head.', 'examples')
    github.comments.last['body'] = github.comments.last['body'].gsub("\n", "\r\n")
    publish(github, body: 'Third head.', nonce: '22222222')

    assert_includes carried(github), "![View](#{asset('home')})"
  end

  def test_a_history_section_that_no_longer_parses_refuses_before_posting
    [%r{<!-- /shaka:ui-history-from -->}, /<!-- shaka:ui-history-from [^\n]*-->/,
     %r{<!-- /shaka:ui-history -->}].each do |removed|
      github = GitHub.new([earlier_check(1, 'home')])
      second_check(github, 'Second head.', 'examples')
      github.comments.last['body'] = github.comments.last['body'].sub(removed, '')

      assert_raises(Shaka::Error) { publish(github, body: 'Third head.', nonce: '22222222') }
      assert_equal 1, github.posts.length
    end
  end

  def test_a_publisher_note_on_an_earlier_check_stays_out_of_the_carried_text
    github = GitHub.new([])
    publish(github, body: "![Home](#{asset('home')})", publisher_note: 'Posted for a reviewer.', nonce: '11111111')
    publish(github, body: 'Home changed.', nonce: '22222222')

    refute_includes carried(github), 'Posted for a reviewer.'
    refute_includes carried(github), '# Verification'
  end

  def test_replaced_marks_survive_when_an_earlier_fold_failed
    first = earlier_check(1, 'home', 'examples', 'people')
    github = GitHub.new([first.dup])
    publish(github, body: 'Examples redone.', retire: [asset('examples')], nonce: '11111111')
    github.comments.first['body'] = first['body']
    publish(github, body: 'People redone.', retire: [asset('people')], nonce: '22222222')

    %w[examples people].each { |name| assert_includes carried(github), "Replaced at `aaaaaaa`: #{asset(name)}" }
  end
end

class UiCheckCommandTest < Minitest::Test
  def test_missing_head_or_content_is_a_usage_error
    _out, err = capture_io { assert_equal 1, Shaka::UiCheck.run(['example/test', '1', '--content-file', 'x.json']) }
    assert_includes err, 'missing argument: --head'

    _out, err = capture_io { assert_equal 1, Shaka::UiCheck.run(['example/test', '1', '--head', 'a' * 40]) }
    assert_includes err, 'Usage: shaka ui-check'
  end
end

# Stands in for gh and GitHub at the command line, as a token of either kind meets them.
module UiCheckGhFake
  COMMIT = 'c' * 40
  PNG = "\x89PNG"
  STATUS = Struct.new(:exitstatus)
  SHAS = { 'git/blobs' => 'b' * 40, 'git/trees' => 't' * 40, 'git/commits' => COMMIT }.freeze
  UPLOAD_REFUSED = 'attaching files requires write access to the repository'

  # Answers gh as GitHub would: `probe` is the installation listing's HTTP status, an upload fails as it does
  # for an installation token unless `upload`, and `refuse` names a Git data endpoint that answers 403.
  def fake_gh(calls, probe: 200, refuse: nil, upload: probe != 200, failure: UPLOAD_REFUSED)
    lambda do |argv, stdin_data:|
      calls << [argv, stdin_data]
      path = argv[2].to_s
      return ['', failure, STATUS.new(1)] if argv.include?('--attach') && !upload
      return ['', "gh: Refused. (HTTP #{probe})", STATUS.new(1)] if path == 'installation/repositories' && probe != 200
      return ['', 'gh: Not accessible by integration (HTTP 403)', STATUS.new(1)] if refuse && path.end_with?(refuse)

      [answer(argv, path), '', STATUS.new(0)]
    end
  end

  def answer(argv, path)
    return 'https://github.com/example/test/pull/1#issuecomment-9' if argv[1] == 'pr'
    return JSON.generate('ref' => 'refs/shaka/ui-checks/1') if path.end_with?('git/refs')

    JSON.generate('sha' => SHAS.find { |suffix, _sha| path.end_with?(suffix) }&.last)
  end

  # Posts two captures as an installation token: one the body references, one it leaves out.
  def post_as_installation(body: nil, calls: [], after: 'after.png', label: 'After', **fake)
    github = Shaka::GitHub.new('example/test', '1', runner: fake_gh(calls, **fake))
    Dir.mktmpdir do |dir|
      before = File.join(dir, 'before view.png')
      File.binwrite(before, PNG)
      File.binwrite("#{dir}/#{after}", 'after')
      github.post_comment(body&.gsub('AFTER', "#{dir}/#{after}") || "Before: ![Before](#{before})",
                          attachments: ["#{before}#Before", "#{dir}/#{after}##{label}"])
    end
    calls
  end

  def linked(name) = "https://github.com/example/test/blob/#{COMMIT}/ui-check/#{name}?raw=true"
end

class UiCheckPostCommentTest < Minitest::Test
  include UiCheckGhFake

  def test_gh_receives_the_body_on_stdin_and_each_capture_as_an_attachment
    calls = []
    github = Shaka::GitHub.new('example/test', '1', runner: fake_gh(calls, probe: 403))
    github.post_comment('Checked.', attachments: ['a.png#After'])

    assert_equal [[%w[gh pr comment 1 --repo example/test --body-file - --attach a.png#After], 'Checked.']], calls
  end

  def test_an_installation_token_whose_upload_succeeds_never_commits
    calls = []
    github = Shaka::GitHub.new('example/test', '1', runner: fake_gh(calls, upload: true))
    github.post_comment('Checked.', attachments: ['a.png#After'])

    assert_equal(['comment'], calls.map { |argv, _input| argv[2] })
  end

  def test_a_refused_upload_from_another_token_keeps_its_own_error
    calls = []
    github = Shaka::GitHub.new('example/test', '1', runner: fake_gh(calls, probe: 403, upload: false))

    error = assert_raises(Shaka::Error) { github.post_comment('Checked.', attachments: ['a.png#After']) }

    assert_match(/gh pr comment failed \(exit 1\): #{UPLOAD_REFUSED}/o, error.message)
    assert_equal(%w[comment installation/repositories], calls.map { |argv, _input| argv[2] })
  end

  def test_an_installation_token_whose_post_fails_for_another_reason_writes_nothing
    calls = []
    github = Shaka::GitHub.new('example/test', '1', runner: fake_gh(calls, failure: 'GraphQL: Could not resolve'))

    error = assert_raises(Shaka::Error) { github.post_comment('Checked.', attachments: ['a.png#After']) }

    assert_match(/Could not resolve/, error.message)
    assert_equal(['comment'], calls.map { |argv, _input| argv[2] })
  end

  def test_an_installation_token_commits_the_captures_under_a_ref
    calls = post_as_installation
    git = %w[blobs blobs trees commits refs].map { |kind| "repos/example/test/git/#{kind}" }

    assert_equal(['comment', 'installation/repositories', *git, 'comment'], calls.map { |argv, _input| argv[2] })
    assert_equal({ 'content' => [PNG].pack('m0'), 'encoding' => 'base64' }, JSON.parse(calls[2][1]))
    assert_equal({ 'ref' => "refs/shaka/ui-checks/1/#{COMMIT}", 'sha' => COMMIT }, JSON.parse(calls[6][1]))
  end

  def test_the_captures_sit_in_their_own_folder_of_the_commit
    tree = JSON.parse(post_as_installation[4][1]).fetch('tree')

    assert_equal(%w[ui-check/0-before-view.png ui-check/1-after.png], tree.map { |entry| entry['path'] })
  end

  def test_an_installation_token_posts_without_attaching_and_links_each_capture_at_its_commit
    argv, body = post_as_installation.last

    assert_equal %w[gh pr comment 1 --repo example/test --body-file -], argv
    assert_equal "Before: ![Before](#{linked('0-before-view.png')})\n![After](#{linked('1-after.png')})\n", body
    assert_equal [linked('0-before-view.png'), linked('1-after.png')], Shaka::UiCheck::Captures.urls(body)
  end

  def test_a_body_over_the_limit_writes_nothing
    calls = []

    error = assert_raises(Shaka::Error) { post_as_installation(body: 'x' * 65_500, calls:) }

    assert_match(/over GitHub's limit of 65536/, error.message)
    assert_equal(%w[comment installation/repositories], calls.map { |argv, _input| argv[2] })
  end

  def test_an_appended_recording_is_a_link_since_github_plays_only_uploaded_videos
    _argv, body = post_as_installation(after: 'demo.mp4').last

    assert_includes body, "\n[After](#{linked('1-demo.mp4')})\n"
  end

  def test_a_placed_capture_keeps_a_caption_with_escaped_brackets
    _argv, body = post_as_installation(body: '![After \[mobile\]](AFTER) and ![Rec \[1\]](AFTER)').last

    assert_equal "![After \\[mobile\\]](#{linked('1-after.png')}) and ![Rec \\[1\\]](#{linked('1-after.png')})\n" \
                 "![Before](#{linked('0-before-view.png')})\n", body
  end

  def test_an_appended_label_is_one_line_of_text_that_cannot_end_the_link_or_hold_a_marker
    label = "After]\r\r<!-- shaka:ui-history -->"
    _argv, body = post_as_installation(body: 'Checked.', label:).last

    assert_includes body, "![After\\] &lt;!-- shaka:ui-history -->](#{linked('1-after.png')})"
    refute_includes body, '<!--'
  end

  def test_a_placed_recording_is_refused_before_any_git_write
    calls = []

    error = assert_raises(Shaka::Error) { post_as_installation(body: '![Demo](AFTER)', after: 'demo.mp4', calls:) }

    assert_match(/Leave the recording .*demo\.mp4 out of the body/, error.message)
    assert_equal(%w[comment installation/repositories], calls.map { |argv, _input| argv[2] })
  end

  def test_a_refused_git_write_names_the_permission_it_needs
    error = assert_raises(Shaka::Error) { post_as_installation(refuse: 'git/blobs') }

    assert_match(%r{Contents: write permission on example/test}, error.message)
  end

  def test_a_failed_token_probe_after_a_refused_upload_reports_the_upload_and_commits_nothing
    calls = []
    github = Shaka::GitHub.new('example/test', '1', runner: fake_gh(calls, probe: 502, upload: false))

    error = assert_raises(Shaka::Error) { github.post_comment('Checked.', attachments: ['a.png#After']) }

    assert_match(/gh pr comment failed/, error.message)
    assert_equal(%w[comment installation/repositories], calls.map { |argv, _input| argv[2] })
  end

  def test_a_comment_without_captures_never_asks_about_the_token
    calls = []
    Shaka::GitHub.new('example/test', '1', runner: fake_gh(calls)).post_comment('Checked.')

    assert_equal [%w[gh pr comment 1 --repo example/test --body-file -]], calls.map(&:first)
  end
end

class UiCheckRepositoryCaptureTest < Minitest::Test
  include UiCheckFixture

  def committed(name) = UiCheckFixture.committed("0-#{name}.png")

  def test_a_repository_hosted_capture_is_carried_and_retired_like_an_upload
    first = UiCheckFixture.row(1, "#{BYLINE}<!-- shaka:ui-check-#{OLD}-00000001 -->\n# Verification\n\n" \
                                  "![Home](#{committed('home')})\n\n![People](#{committed('people')})\n")
    github = GitHub.new([first])
    publish(github, body: 'People redone.', retire: [committed('people')])

    assert_includes carried(github), "![Home](#{committed('home')})"
    assert_includes carried(github), "Replaced at `aaaaaaa`: #{committed('people')}"
  end

  def test_an_ordinary_raw_file_link_is_not_a_capture
    link = "https://github.com/example/test/blob/#{'d' * 40}/config.yml?raw=true"

    assert_empty Shaka::UiCheck::Captures.urls("See [config](#{link}).")
    assert_empty Shaka::UiCheck::Captures.urls("#{UiCheckFixture.committed('0-home.png')}ish")
    assert_empty Shaka::UiCheck::Captures.urls("[x](#{UiCheckFixture.committed('0-home.png')}/extra)")
  end

  def test_committed_links_listed_together_each_count
    home = UiCheckFixture.committed('0-home.png')
    people = UiCheckFixture.committed('1-people.png')

    assert_equal [home, people], Shaka::UiCheck::Captures.urls("Replaced at `aaaaaaa`: #{home}, #{people}")
  end
end
