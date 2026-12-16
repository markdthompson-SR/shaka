# frozen_string_literal: true

require_relative 'publication_test'
require_relative 'github_helper'
require_relative 'cli_opening_check_fakes'
require 'shaka/review_reply'
require 'shaka/task_start'
require 'shaka/usage/publisher_attribution'
require 'shaka/walkthrough/notes'

# https://github.com/shakacode/shaka/issues/1519: a bare `<pre>` in `intent.root_cause` on #1495
# published without complaint and turned the rest of Intent into one preformatted block on GitHub.
class PublicationRawHtmlTest < Minitest::Test
  include GitHubHelper

  HEAD = 'a' * 40
  IDENTITY = PublicationRegressionTest::IDENTITY
  RAW_SAMPLES = [
    'Uses <pre> for output.', 'Closes </pre> early.', 'Opens <details> manually.', 'Closes </div>.',
    'Adds <table class="x">.', 'Breaks with <br/> here.', 'Links <a href="https://example.com">x</a>.',
    "Starts block\n<pre\nwithout closing bracket.", "Wraps a <b\nc> span.", '<!-- hidden comment',
    '<!DOCTYPE html>', '<?xml version="1.0"?>', 'Escaped backslash \\\\<pre> stays raw.',
    'Escaped backticks \\`<pre>\\` stay raw.', "```html\n<pre>unclosed fence",
    "> ```html\n> <pre>quoted\n\nBare <div> after quote.\n\n```",
    "    ~~~\n\n<pre>\n\n    ~~~\n\nFollowing prose.", "- Item\n\nNormal.\n\n    ~~~\n\n<pre>\n\n    ~~~",
    "## Literal `\n<pre>\nFollowing prose `", "> Show a literal `\n> ## Heading\n> Output <pre> then a literal `",
    "- a `\n- <pre>\n- b `", 'Text <span title=a\_b>hi</span>', "-     ~~~\n  <pre>\n  ~~~",
    "> First `\n> ===\n> Output <pre> then `", "Show `\n```\ncode\n```\nOutput <pre> then `",
    'Output <pre title="`"> then a literal `.', 'See [example](<pre> and continue.', 'See [<pre>](<README>).',
    "Outside `\n> Shows <pre> then `", 'See [outer [inner](https://example.com)](<pre>).',
    "- item\n\n>     ~~~\n>   <pre>\n>     ~~~", "- <pre\nrest", 'See \\[example](<br>).', 'List<String>.'
  ].freeze
  NESTED_DESCRIPTION_CASES = {
    'decisions[0]' => { 'decisions' => ['Keep <pre> or remove it?'] },
    'intent.task_understanding.goal' => {
      'intent' => INTENT.merge('task_understanding' => { 'goal' => 'Fix <pre> bug.', 'done_when' => 'Tests pass.',
                                                         'confirmed' => true })
    },
    'intent.review_focus[0].reason' => {
      'intent' => INTENT.merge('review_focus' => [{ 'path' => 'lib/a.rb', 'reason' => 'strips <pre> tags.' }])
    },
    'verification.checks[0]' => {
      'verification' => VERIFICATION.merge('checks' => ['`bin/test` proved <pre> stays plain.'])
    },
    'sections[0].heading' => { 'sections' => [{ 'heading' => 'Fix <pre> handling', 'body' => 'Body.' }] },
    'sections[0].body' => { 'sections' => [{ 'heading' => 'Notes', 'body' => 'Bare <div> here.' }] },
    'details[0].body' => { 'details' => [{ 'summary' => 'Extra', 'body' => 'Bare <pre> inside details.' }] },
    'table.rows[0][1]' => { 'table' => { 'columns' => %w[Check Result], 'rows' => [['test', '<pre>fail']] } },
    'table.rows[0][0]' => { 'table' => { 'columns' => %w[Check Result], 'rows' => [['a\\<br>b', 'ok']] } },
    'steps_besides_merging[0].step' => {
      'steps_besides_merging' => [{ 'when' => 'after merge', 'step' => 'Update \\<br> template', 'who' => 'owner',
                                    'where' => 'app', 'verify' => 'load page' }]
    },
    'risk_record.body' => { 'risk_record' => { 'summary' => 'R1', 'body' => 'Uses <pre> block.' } },
    'task_history' => { 'task_history' => 'Started after <pre> broke #1495.' }
  }.freeze
  WALKTHROUGH_CASES = {
    'summary' => { 'summary' => 'Removed bare <pre> output.' },
    'sections[0].body' => { 'sections' => [{ 'heading' => 'Flow', 'body' => 'Closes </details> early.' }] },
    'details[0].body' => { 'details' => [{ 'summary' => 'Extra', 'body' => 'Raw <div> block.' }] },
    'table.rows[0][0]' => { 'table' => { 'columns' => %w[Area], 'rows' => [['<pre>']] } },
    'notes[0].body' => { 'notes' => [{ 'path' => 'lib/a.rb', 'from' => 'def f', 'body' => 'Watch <pre> here.' }] }
  }.freeze

  def description(**changes) = PublicationRegressionTest.new('content').description_content(**changes)
  def reply(**changes) = { 'identity' => IDENTITY, 'summary' => 'Fixed in abc1234.' }.merge(changes)
  def walkthrough(**changes) = { 'identity' => IDENTITY, 'summary' => 'Walkthrough.', 'head' => HEAD }.merge(changes)

  def test_bare_pre_in_intent_root_cause_is_refused_naming_the_field_and_suggesting_backticks
    intent = INTENT.merge('root_cause' => 'The renderer used JSON.pretty_generate inside <pre>, and more text.')
    error = assert_raises(Shaka::Error) { Shaka::Publication.description(description('intent' => intent)) }

    assert_includes error.message, 'intent.root_cause'
    assert_includes error.message, '<pre>'
    assert_includes error.message, 'backticks'
  end

  def test_block_and_inline_html_tags_and_comments_are_refused
    RAW_SAMPLES.each do |text|
      error = assert_raises(Shaka::Error, text.inspect) { Shaka::Publication.description(description('summary' => text)) }
      assert_includes error.message, 'summary', text.inspect
      assert_includes error.message, 'backticks', text.inspect
    end
  end

  def test_nested_description_prose_fields_name_their_path
    NESTED_DESCRIPTION_CASES.each do |field, changes|
      error = assert_raises(Shaka::Error, field) { Shaka::Publication.description(description(**changes)) }
      assert_includes error.message, field
    end
  end

  def test_refused_description_writes_nothing_to_github
    github = client(response({ 'id' => 1, 'number' => 42, 'body' => '' }))
    bad = description('intent' => INTENT.merge('root_cause' => 'Bare <pre> tag.'))

    error = assert_raises(Shaka::Error) { github.description { Shaka::Publication.description(bad) } }
    assert_includes error.message, 'intent.root_cause'
    assert_equal 1, @calls.size, 'only the pull request read may happen'
  end

  def test_walkthrough_prose_and_notes_refuse_raw_html_before_writing
    WALKTHROUGH_CASES.each do |field, changes|
      error = assert_raises(Shaka::Error, field) { Shaka::Publication.walkthrough(walkthrough(**changes)) }
      assert_includes error.message, field
      assert_includes error.message, 'backticks'
    end
  end

  def test_direct_walkthrough_notes_refuse_raw_html_before_github_reads
    note = walkthrough('notes' => [{ 'path' => 'lib/a.rb', 'from' => 'def bare', 'body' => 'Bare <pre> note.' }])
    error = assert_raises(Shaka::Error) { Shaka::Walkthrough::Notes.resolve(note, client) }
    assert_includes error.message, 'notes[0].body'
    assert_empty @calls
  end

  def test_reply_prose_refuses_raw_html_before_any_github_call
    bad_reply = reply('summary' => 'Fixed the <pre> rendering issue.',
                      'reviews' => ['https://github.com/owner/repo/pull/42#issuecomment-1'])
    error = assert_raises(Shaka::Error) { Shaka::ReviewReply.compose(bad_reply, client) }
    assert_includes error.message, 'summary'
    assert_includes error.message, 'backticks'
    assert_empty @calls
  end
end

# Code examples, Markdown autolinks, plain comparisons, locators, and escaped fields still render.
class PublicationRawHtmlAllowedTest < Minitest::Test
  include GitHubHelper

  CODE_LINES = { 'type' => 'file', 'encoding' => 'base64',
                 'content' => ["def bare(html) = html.gsub(%r{<pre\\b.*?</pre>}m, '')\n"].pack('m') }.freeze
  SAFE_PROSE = [
    'Wrap `<pre>` and `` `<details>` `` and ```<table>``` in code.',
    "```html\n<pre>inside backtick fence</pre>\n```",
    "````markdown\n```html\n<pre>nested fence</pre>\n```\n````",
    "~~~\n<div>inside tilde fence</div>\n~~~",
    "  ```html\n  <pre>indented fence</pre>\n  ```",
    "- Example:\n\n  ~~~\n  <pre>list tilde fence</pre>\n  ~~~",
    "- Example:\n\n    ~~~\n    <pre>four-space list tilde fence</pre>\n    ~~~",
    "- ~~~\n  <pre>marker-line list fence</pre>\n  ~~~",
    "> - ~~~\n>   <pre>quoted list fence</pre>\n>   ~~~",
    "> ```html\n> <pre>quoted fence</pre>\n> ```",
    'Escaped \<pre> and \\\\\<pre> stay literal.',
    'Autolinks <https://example.com/a> and <mailto:dev@example.com> and <dev@example.com>.',
    'Angle links [README](<README>), [Guide [API [README]]](<README>), and [a `]` b](<README>) work.',
    'Angle URL [#1519](<https://github.com/shakacode/shaka/issues/1519> "issue") works.',
    "Multiline link [label](<README>\n \"title\") and linked image [![img](https://example.com/a.png)](<README>).",
    "`multiline code\n2. <pre>` stays code.",
    'Comparisons a < b && c > d, <$0.01, 1<x && y>2, and Map<K, V> stay plain.',
    'Adjacent code spans foo<`bar`baz> and a <div `x`> stay plain.',
    "Separate paragraphs a <b\n\nand c> d stay plain."
  ].join("\n\n").freeze

  def description(**changes) = PublicationRegressionTest.new('content').description_content(**changes)
  def reply(**changes) = { 'identity' => PublicationRawHtmlTest::IDENTITY, 'summary' => 'Fixed.' }.merge(changes)

  def walkthrough(**changes)
    { 'identity' => PublicationRawHtmlTest::IDENTITY, 'summary' => 'Walkthrough summary.',
      'head' => PublicationRawHtmlTest::HEAD }.merge(changes)
  end

  def test_comment_and_provenance_omission_reason_refuse_raw_html
    assert_includes assert_raises(Shaka::Error) { Shaka::Publication.comment(reply('summary' => 'Raw <div>.')) }
      .message, 'summary'
    provenance = PUBLIC_PROVENANCE.merge('task_source' => 'issue', 'task_tracker' => 'linear', 'task_key' => 'ENG-1',
                                         'task_url_omission_reason' => 'Private <pre> tracker.')
    error = assert_raises(Shaka::Error) { Shaka::Publication.description(description('provenance' => provenance)) }
    assert_includes error.message, 'provenance.task_url_omission_reason'
  end

  def test_stringified_table_cells_and_start_comments_enforce_raw_html
    bad = description('table' => { 'columns' => %w[C], 'rows' => [[{ '<br>' => 1 }]] })
    assert_includes assert_raises(Shaka::Error) { Shaka::Publication.description(bad) }.message, 'table.rows[0][0]'
    ok_table = description('table' => { 'columns' => %w[C], 'rows' => [['<pre']] })
    assert_includes Shaka::Publication.description(ok_table), '| <pre |'

    start = { 'identity' => PublicationRawHtmlTest::IDENTITY, 'summary' => 'Starting.',
              'wip' => PublicationWipDetailsTest::WIP }
    assert_includes Shaka::TaskStart.compose(start), 'Starting.'
    bad_wip = start.merge('wip' => PublicationWipDetailsTest::WIP.merge('state' => 'Blocked on <pre>'))
    assert_includes assert_raises(Shaka::Error) { Shaka::TaskStart.compose(bad_wip) }.message, 'wip.state'
  end

  def test_code_spans_fenced_blocks_escapes_autolinks_and_comparisons_still_render
    content = description('sections' => [{ 'heading' => 'Safe', 'body' => SAFE_PROSE }])
    assert_includes Shaka::Publication.description(content), 'Wrap `<pre>`'
    assert_includes Shaka::Publication.walkthrough(walkthrough('summary' => SAFE_PROSE)), 'Wrap `<pre>`'
    assert_includes Shaka::Publication.comment(reply('summary' => SAFE_PROSE)), 'Wrap `<pre>`'
  end

  def test_description_code_locators_and_escaped_fields_may_contain_html_tags
    focus = [{ 'path' => 'lib/rendered_prose.rb', 'from' => 'def bare(html) = html.gsub(%r{<pre\\b.*?</pre>}m, \'\')',
               'reason' => 'strips `<pre>` blocks.' }]
    rendered = Shaka::Publication.description(
      description('intent' => INTENT.merge('review_focus' => focus),
                  'details' => [{ 'summary' => 'Docs for </summary> tags', 'body' => 'See `<summary>`.' }],
                  'risk_record' => { 'summary' => 'R1 <class>', 'body' => 'Safe `<pre>`.' })
    )
    assert_includes rendered, 'strips `<pre>` blocks.'
  end

  def test_walkthrough_code_locators_and_note_anchors_may_contain_html_tags
    wt = walkthrough(
      'code_links' => { 'bare' => { 'path' => 'lib/rendered_prose.rb', 'from' => '<pre\\b' } },
      'notes' => [{ 'path' => 'lib/rendered_prose.rb', 'from' => '<pre\\b', 'body' => 'Uses `<pre>` regex.' }]
    )
    assert_includes Shaka::Publication.walkthrough(wt), 'Walkthrough summary.'
    github = client(response([{ 'name' => 'rendered_prose.rb', 'type' => 'file' }]), response(CODE_LINES))
    assert_equal 1, Shaka::Walkthrough::Notes.resolve(wt, github).size
  end

  def test_shaka_markers_and_risk_record_fold_tags_keep_their_specific_errors
    marker_error = assert_raises(Shaka::Error) do
      Shaka::Publication.description(description('summary' => 'Quotes <!-- shaka:begin --> here.'))
    end
    assert_includes marker_error.message, 'quotes the Shaka marker'

    fold_error = assert_raises(Shaka::Error) do
      Shaka::Publication.description(description('risk_record' => { 'summary' => 'R1', 'body' => '</details>' }))
    end
    assert_includes fold_error.message, 'details or summary tags'
  end
end

# Exercises the real `shaka description` CLI boundary with resolved deployment and review links.
class CliDescriptionRawHtmlTest < Minitest::Test
  include CliOpeningCheckFakes

  COMMAND = SHAKA_COMMAND
  ROOT = File.expand_path('..', __dir__)
  SUMMARY = 'Refuses raw HTML outside code.'
  HEAD = 'c' * 40

  def description_content
    extra = { 'deployment' => 'https://preview.example/pr-1',
              'review' => 'https://github.com/owner/repo/pull/1#issuecomment-7' }
    extra['intent'] = INTENT.merge('root_cause' => @root_cause) if @root_cause
    super.merge(extra)
  end

  def fake_gh
    <<~RUBY
      require 'json'
      raw = STDIN.read
      request = raw.strip.empty? ? {} : JSON.parse(raw)
      case ARGV[1]
      when 'repos/owner/repo/pulls/1'
        if ARGV.include?('PATCH')
          File.write(File.join(ENV.fetch('HOME'), 'published.md'), request.fetch('body'))
          puts JSON.generate(request)
        else
          puts JSON.generate('body' => '', 'head' => { 'sha' => '#{HEAD}' }, 'changed_files' => 1,
                             'additions' => 5, 'deletions' => 0)
        end
      when 'user' then puts JSON.generate('login' => 'owner')
      when %r{issues/1/comments} then puts JSON.generate([])
      when %r{pulls/1/files} then puts JSON.generate([{ 'filename' => 'lib/a.rb', 'status' => 'modified' }])
      when 'markdown' then puts JSON.generate('<table></table>' * 10)
      when 'graphql'
        refs = { 'totalCount' => 0, 'nodes' => [] }
        puts JSON.generate('data' => { 'repository' => { 'pullRequest' => { 'closingIssuesReferences' => refs } } })
      else abort "unexpected gh request: \#{ARGV.inspect}"
      end
    RUBY
  end

  def test_cli_description_publishes_clean_prose_with_review_and_deployment_links
    @root_cause = 'The renderer used `JSON.pretty_generate` inside `<pre>`.'
    Dir.mktmpdir do |dir|
      _output, error, status = run_description(dir)

      assert_predicate status, :success?, error
      assert_includes File.read(File.join(dir, 'published.md')), 'https://preview.example/pr-1'
    end
  end

  def test_cli_description_refuses_bare_pre_in_root_cause_before_writing
    @root_cause = 'The renderer used JSON.pretty_generate inside <pre>, and more text.'
    Dir.mktmpdir do |dir|
      _output, error, status = run_description(dir)

      refute_predicate status, :success?
      assert_includes error, 'intent.root_cause'
      assert_includes error, '<pre>'
      assert_includes error, 'backticks'
      refute_path_exists File.join(dir, 'published.md')
    end
  end

  def test_cli_walkthrough_note_refuses_raw_html_before_invoking_gh
    Dir.mktmpdir do |dir|
      sentinel = stub_sentinel_gh(dir)
      note = { 'path' => 'a.rb', 'from' => 'x', 'body' => 'Bare <pre>.' }
      path = write_json(dir, 'wt.json', { 'identity' => {}, 'summary' => 'Ok.', 'notes' => [note] })
      _out, err, status = run_cli(dir, 'walkthrough', 'owner/repo', '1', '--head', HEAD, '--content-file', path)
      refute_predicate status, :success?
      assert_includes err, 'notes[0].body'
      refute_path_exists sentinel
    end
  end

  def test_cli_reply_refuses_raw_html_before_invoking_gh
    Dir.mktmpdir do |dir|
      sentinel = stub_sentinel_gh(dir)
      path = write_json(dir, 'reply.json', { 'identity' => {}, 'summary' => 'Fixed <pre> issue.' })
      _out, err, status = run_cli(dir, 'reply', 'owner/repo', '1', '--key', 'fix-1', '--content-file', path)
      refute_predicate status, :success?
      assert_includes err, 'summary'
      refute_path_exists sentinel
    end
  end

  private

  def stub_sentinel_gh(dir)
    sentinel = File.join(dir, 'called')
    File.write(File.join(dir, 'gh'), "#!/bin/sh\ntouch #{sentinel}\nexit 1\n")
    File.chmod(0o755, File.join(dir, 'gh'))
    sentinel
  end

  def write_json(dir, name, payload)
    path = File.join(dir, name)
    File.write(path, JSON.generate(payload))
    path
  end

  def run_cli(dir, *)
    env = Shaka::PublisherAttribution::HOST_VARIABLES.to_h { |v| [v, nil] }
    Open3.capture3(env.merge('PATH' => "#{dir}:#{ENV.fetch('PATH')}"), *COMMAND, *)
  end
end
