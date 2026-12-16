# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'shaka/github'

# A fake `gh` for one pull request's comments, refusing or answering the renderer as the test sets.
module DeferredRenderingRunner
  STATUS = Struct.new(:exitstatus)
  URL = 'https://github.com/owner/repo/pull/42#issuecomment-9'
  COMMENTS = 'repos/owner/repo/issues/42/comments'

  private

  def publish(body: 'Hello.', **)
    Shaka::GitHub.new('owner/repo', 42, runner: method(:answer)).reply(body:, key: 'loop', **)
  end

  def mark = '<!-- shaka:reply:loop -->'
  def created = @calls.select { |argv, _| argv.include?(COMMENTS) && argv.include?('POST') }
  def deleted? = @calls.any? { |argv, _| argv.include?('DELETE') }

  def answer(argv, stdin_data:)
    @calls << [argv, stdin_data]
    path = argv[2]
    return @markdown if path == 'markdown'
    return delete_answer(argv) if argv.include?('DELETE')
    return json({ 'number' => 42 }) if path == 'repos/owner/repo/pulls/42'
    return json({ 'login' => 'agent' }) if path == 'user'
    return json(@comments) if path.start_with?('repos/owner/repo/issues/42/comments?')

    stored(argv, stdin_data)
  end

  def stored(argv, stdin_data)
    body = @stored_body || (argv.include?('GET') ? @comments.first['body'] : JSON.parse(stdin_data)['body'])
    json({ 'id' => 9, 'body' => body, 'html_url' => URL }.merge(@stored_html ? { 'body_html' => @stored_html } : {}))
  end

  # GitHub sends X-Accepted-GitHub-Permissions only when gh is asked for the response headers.
  def delete_answer(argv)
    return ['', '', STATUS.new(0)] unless @delete_fails
    return ['', 'gh: Server Error (HTTP 500)', STATUS.new(1)] unless @delete_fails == :forbidden

    headers = "HTTP/2.0 403 Forbidden\r\nX-Accepted-Github-Permissions: issues=write\r\n\r\n{}"
    [argv.include?('--include') ? headers : '{}', 'gh: Resource not accessible by integration (HTTP 403)',
     STATUS.new(1)]
  end

  def json(value) = [JSON.generate(value), '', STATUS.new(0)]
end

# A comment published where GitHub refuses `POST /markdown`, as Claude Code cloud sessions do.
class DeferredRenderingTest < Minitest::Test
  include DeferredRenderingRunner

  REFUSED = 'gh: This GitHub API path is not available: sessions are bound to their configured repositories. (HTTP 403)'
  FULL = 'Accept: application/vnd.github.full+json'

  def setup
    @calls = []
    @stored_html = '<p>Fine.</p>'
    @markdown = ['', REFUSED, STATUS.new(1)]
    @comments = []
  end

  def test_a_refused_renderer_checks_the_stored_comment_after_writing
    checked = []
    written = publish(stored_check: ->(html) { checked << html })

    assert_equal [9, nil], written.values_at('id', 'body_html')
    assert_equal [@stored_html], checked
    assert_includes created.first.first, FULL
    refute_predicate self, :deleted?
  end

  def test_a_new_comment_that_fails_its_stored_check_or_breaks_it_is_deleted
    [Shaka::Error, TypeError].each do |failure|
      error = assert_raises(Shaka::Error) { publish(stored_check: ->(_) { raise failure, 'Layout broke.' }) }
      assert_equal 'Layout broke. The comment was deleted.', error.message
    end
    assert_predicate self, :deleted?
  end

  def test_a_changed_comment_that_fails_its_stored_check_gets_its_earlier_body_back
    @comments = [{ 'id' => 9, 'body' => "#{mark}\nOlder.", 'user' => { 'login' => 'agent' } }]
    @stored_html = '<p>no table</p>'
    error = assert_raises(Shaka::Error) { publish(body: "| a |\n| --- |\n| b |", stored_check: ->(_) {}) }

    assert_match(/rendered 0 of 1 table.*The comment was restored\.\z/, error.message)
    restore = @calls.find { |argv, input| argv.include?('PATCH') && JSON.parse(input)['body'] == "#{mark}\nOlder." }
    refute_nil restore
  end

  def test_an_unchanged_comment_is_read_back_and_never_rewritten
    @comments = [{ 'id' => 9, 'body' => "#{mark}\nHello.", 'user' => { 'login' => 'agent' }, 'html_url' => URL }]
    error = assert_raises(Shaka::Error) { publish(stored_check: ->(_) { raise Shaka::Error, 'Layout broke.' }) }

    assert_equal "Layout broke. The same text was already published at #{URL}.", error.message
    assert(@calls.any? { |argv, _| argv.include?('repos/owner/repo/issues/comments/9') && argv.include?(FULL) })
    refute(@calls.any? { |argv, _| argv.include?('PATCH') || argv.include?('DELETE') })
  end

  def test_a_stored_body_that_differs_from_the_submitted_one_is_taken_back
    @stored_body = "#{mark}\nHello. "
    error = assert_raises(Shaka::Error) { publish(stored_check: ->(_) {}) }

    assert_match(/stored body does not match.*deleted/, error.message)
  end

  def test_missing_stored_rendering_takes_the_write_back
    @stored_html = nil
    error = assert_raises(Shaka::Error) { publish(stored_check: ->(_) {}) }

    assert_match(/no stored rendering.*deleted/, error.message)
  end

  # A refused undo also names the permission GitHub accepts for the delete.
  def test_a_failed_undo_names_the_live_comment
    { true => 'Undoing the write failed', forbidden: 'issues=write' }.each do |failure, detail|
      @delete_fails = failure
      error = assert_raises(Shaka::Error) { publish(stored_check: ->(_) { raise Shaka::Error, 'Layout broke.' }) }

      assert_includes error.message, detail
      assert_includes error.message, URL
    end
  end

  def test_an_answering_renderer_after_a_refused_preflight_still_runs_the_check_before_writing
    @markdown = ['<p>Hello.</p>', '', DeferredRenderingRunner::STATUS.new(0)]
    assert_raises(Shaka::Error) { publish(stored_check: ->(_) { raise Shaka::Error, 'Layout broke.' }) }
    assert_empty created
  end

  def test_without_an_opt_in_a_refused_renderer_stops_before_writing
    error = assert_raises(Shaka::Error) { publish }

    assert_includes error.message, 'POST /markdown'
    assert_empty created
  end

  def test_other_renderer_failures_and_source_escapes_stop_before_writing
    @markdown = ['', 'gh: Bad credentials (HTTP 401)', STATUS.new(1)]
    assert_raises(Shaka::Error) { publish(stored_check: ->(_) {}) }
    @markdown = ['', REFUSED, STATUS.new(1)]
    ['Line one\nline two', 'Line one&#92;nline two'].each do |body|
      error = assert_raises(Shaka::Error) { publish(body:, stored_check: ->(_) {}) }
      assert_includes error.message, 'literal escape'
    end
    assert_empty created
  end

  # Break caught: backslash-escaped backticks make a source check misread prose as code.
  def test_an_escape_the_source_check_misses_is_caught_in_the_stored_comment
    @stored_html = '<p>Use `x \n` ok</p>'
    error = assert_raises(Shaka::Error) { publish(body: 'Use \`x \n\` ok', stored_check: ->(_) {}) }

    assert_match(/literal escape.*deleted/, error.message)
  end

  def test_a_table_inside_a_quoted_report_cannot_stand_in_for_a_broken_one_around_it
    report = "| r |\n| --- |\n| s |"
    @stored_html = '<table></table>'
    body = "| a | b |\n| --- |\n| c |\n\n#{report}"
    error = assert_raises(Shaka::Error) { publish(body:, verbatim: [report], stored_check: ->(_) {}) }

    assert_match(/rendered 1 of 2 table.*deleted/, error.message)
  end

  def test_escapes_in_code_pass_and_a_quoted_escape_outside_code_is_taken_back
    report = "Report says \\n literally.\n\n```\nputs 'a\\n'\n```"
    @stored_html = "<pre><code>puts 'a\\n'</code></pre><p><code>&#70;ix \\n</code></p>"
    assert publish(body: "Intro.\n\n```\nputs 'a\\n'\n```", stored_check: ->(_) {})
    assert publish(body: 'Subject <code>&#70;ix &#92;n handling</code>.', stored_check: ->(_) {})

    @stored_html = '<p>Report says \\n literally.</p>'
    error = assert_raises(Shaka::Error) { publish(body: "Intro.\n\n#{report}", verbatim: [report], stored_check: ->(_) {}) }
    assert_match(/literal escape.*deleted/, error.message)
  end
end
