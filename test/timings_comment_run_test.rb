# frozen_string_literal: true

require_relative 'test_helper'
require 'time'
require 'shaka/github/timings_comment'

# Exercises a timings-comment update against the real timings renderer with GitHub calls recorded in memory.
module TimingsCommentRunFixture
  URL = 'https://github.com/owner/repo/pull/1#issuecomment-9'
  MARK = Shaka::TimingsComment::TIMINGS_MARK
  TIMELINE = {
    'opened' => Time.utc(2026, 10, 18, 8), 'merged' => Time.utc(2026, 10, 18, 9), 'labels' => [],
    'steps' => [{ 'id' => 'c' * 16, 'at' => '2026-10-18T08:20:00Z', 'command' => 'evidence run',
                  'check' => 'validate', 'exit' => 0, 'duration_ms' => 60_000 }]
  }.freeze

  # Records every call; the block stands in for the description render that calls prepare.
  class FakeGitHub
    attr_reader :calls, :written_comment
    attr_writer :existing, :refused, :stored

    def initialize(run) = (@run = run) && (@calls = [])

    def description(**)
      @calls << :description
      stamp_existing if @written_before_render
      timeline = @run.prepare(self, { 'identity' => {} }, TIMELINE, {}, 'UTC') || TIMELINE
      details = Shaka::TimingsDetails.for(timeline, 'UTC', comment: timeline['timings_comment']).fetch(0)
      { 'body' => details.fetch('body') }
    end

    # A comment another update wrote after this one began but before it rendered, as a stalled update meets it.
    def later!
      @written_before_render = true
    end

    def stamp_existing
      sleep 0.01
      stamp = "<!-- shaka:timings-rendered #{Time.now.utc.iso8601(3)} -->"
      @existing = { 'id' => 9, 'html_url' => URL, 'body' => "#{Shaka::TimingsComment::TIMINGS_MARK}\n#{stamp}" }
      sleep 0.01
    end

    def timings_comment
      record(:list)
      raise NoMethodError, 'unexpected listing' if @broken

      @existing
    end

    def broken! = (@broken = true)

    def fixed!(existing)
      @broken = false
      @existing = existing
    end

    def verify_timings_rendering(_body) = record(:render)

    def post_timings_comment(body)
      record(:post)
      write_comment(9, body)
    end

    def check_description_structure(_pull) = ''

    def timings_comment_body(_id)
      record(:read)
      @stored || @existing.fetch('body')
    end

    def update_timings_comment(id, body)
      record(:update)
      write_comment(id, body)
    end

    private

    def record(request)
      @calls << request
      raise Shaka::Error, "GitHub refused #{request}" if @refused == request
    end

    def write_comment(id, body)
      @written_comment = body
      { 'id' => id, 'html_url' => URL }
    end
  end

  def publish(preview: false, warnings: [])
    run = Shaka::TimingsComment::Run.new(warn: ->(message) { warnings << message }, preview:)
    github = FakeGitHub.new(run)
    yield github if block_given?
    published = run.publish(github)
    run.after_labels(published) { github.calls << :labels }
    [published, github]
  end

  def assert_inline(published)
    body = published.fetch('body')
    assert_includes body, '**Totals:**'
    refute_includes body, '[the timings comment]'
    refute published.dig('timings_comment', 'linked')
  end

  def assert_comment(body)
    assert_operator body, :start_with?, "#{MARK}\n🤖 "
    assert_match(/^<!-- shaka:timings-rendered \S+ -->$/, body)
    assert_includes body, '## Timings · 1h'
    assert_includes body, '**Totals:**'
    assert_match(/^\| 🟦 Local checks \| .+ \|$/, body)
    assert_match(/^<!-- timeline-steps \{.+\} -->$/, body, 'the next update carries its timings from the comment')
  end

  def existing_comment(url = URL)
    { 'id' => 9, 'html_url' => url, 'body' => "#{MARK}\n🤖 earlier" }
  end
end

# A description update writes a timings comment only when the renderer that writes the body supports it.
class TimingsCommentRunTest < Minitest::Test
  include TimingsCommentRunFixture

  def test_the_first_update_publishes_inline_then_posts_the_comment
    published, github = publish
    assert_equal %i[description list labels post], github.calls
    assert_inline published
    assert published.dig('timings_comment', 'posted')

    assert_includes published.fetch('body'), '<!-- timeline-steps'
    assert_comment github.written_comment
  end

  def test_a_rendering_preview_writes_no_comment
    published, github = publish(preview: true)
    assert_equal %i[description labels], github.calls
    assert_inline published
  end

  def test_timings_rendered_after_this_update_began_are_later_unless_dated_in_the_future
    assert later?(-30)
    refute later?(-90)
    refute later?(3600), 'a clock running ahead must not freeze the comment'
  end

  # Whether a comment stamped this many seconds from now holds timings later than an update begun a minute ago.
  def later?(offset)
    run = Shaka::TimingsComment::Run.new(warn: ->(_) {})
    run.instance_variable_set(:@began, Time.now.utc - 60)
    run.send(:later?, "<!-- shaka:timings-rendered #{(Time.now.utc + offset).iso8601(3)} -->")
  end

  def test_an_unexpected_listing_keeps_every_timing_inline_and_posts_nothing
    warnings = []
    published, github = publish(warnings:, &:broken!)

    assert_inline published
    assert_equal %i[description list labels], github.calls
    assert_match(/timings stay in the description/, warnings.join)
  end

  def test_a_refused_lookup_keeps_the_timings_inline_and_posts_nothing
    published, github = publish { |fake| fake.refused = :list }

    assert_inline published
    assert_nil github.written_comment
  end

  def test_a_failed_existing_comment_update_keeps_the_timings_inline
    %i[render read update].each do |request|
      warnings = []
      published, github = publish(warnings:) do |fake|
        fake.existing = existing_comment
        fake.refused = request
      end

      assert_inline published
      assert_nil github.written_comment
      assert_includes warnings.join, "GitHub refused #{request}"
    end
  end

  def test_a_comment_edited_since_it_was_listed_keeps_the_timings_inline
    { 'A note by a person.' => Shaka::TimingsComment::Run::UNMARKED,
      "#{MARK}\n🤖 changed meanwhile" => Shaka::TimingsComment::Run::CHANGED }.each do |stored, error|
      published, github = publish do |fake|
        fake.existing = existing_comment
        fake.stored = stored
      end

      assert_inline published
      assert_equal error, published.dig('timings_comment', 'error')
      assert_equal %i[description list render read labels], github.calls
    end
  end

  def test_an_owned_comment_with_an_unusable_link_is_neither_linked_nor_posted_again
    published, github = publish { |fake| fake.existing = existing_comment(nil) }

    assert_inline published
    assert_equal %i[description list labels], github.calls
  end

  def test_an_issues_comment_url_is_rendered_as_a_pull_request_comment_url
    published, github = publish { |fake| fake.existing = existing_comment(URL.sub('/pull/', '/issues/')) }

    body = published.fetch('body')
    assert_includes body, "Read every timing in [the timings comment](#{URL})."
    refute_includes body, '**Totals:**'
    refute_includes body, '<!-- timeline-steps', 'the hidden timing lines live in the comment'
    assert_equal({ 'id' => 9, 'html_url' => URL, 'updated' => true, 'linked' => true }, published['timings_comment'])
    assert_equal %i[description list render read update labels], github.calls
    assert_comment github.written_comment
  end

  def test_a_failed_post_after_publication_only_warns
    warnings = []
    published, github = publish(warnings:) { |fake| fake.refused = :post }

    assert_inline published
    assert_nil github.written_comment
    refute published.key?('timings_comment')
    assert_match(/could not be posted/, warnings.join)
  end

  def test_an_older_renderer_writes_no_comment
    Shaka::TimingsDetails.send(:private, :summary)
    published, github = publish
    assert_equal %i[description labels], github.calls
    assert_inline published
  ensure
    Shaka::TimingsDetails.send(:public, :summary)
  end
end

# Which comment an update reads its carried timings from, and when it leaves that comment alone.
class TimingsCommentRunLookupTest < Minitest::Test
  include TimingsCommentRunFixture

  # A preview renders a migrated pull request's carried timings, so it reads the comment, though it writes none.
  def test_a_rendering_preview_reads_the_comment
    run = Shaka::TimingsComment::Run.new(warn: ->(_) {}, preview: true)
    run.lookup(github = FakeGitHub.new(run))
    assert_equal %i[list], github.calls
  end

  # The timeline carried nothing from a comment it could not list, so this update must not replace that comment's
  # timings, even when a second listing would find it.
  def test_a_failed_listing_before_the_render_edits_and_posts_nothing
    run = Shaka::TimingsComment::Run.new(warn: ->(_) {})
    github = FakeGitHub.new(run)
    github.broken!
    assert_nil run.lookup(github)
    github.fixed!(existing_comment)
    published = run.publish(github)
    run.after_labels(published) { github.calls << :labels }

    assert_equal %i[list description labels], github.calls
    assert_inline published
  end

  # Linking it would leave this update's own timings saved nowhere, so they stay inline for the next update to merge.
  def test_a_comment_from_an_update_that_began_later_is_left_alone_and_every_timing_stays_inline
    run = Shaka::TimingsComment::Run.new(warn: ->(_) {})
    github = FakeGitHub.new(run)
    github.later!
    published = run.publish(github)

    assert_inline published
    assert_includes published.fetch('body'), '<!-- timeline-steps'
    refute_includes github.calls, :update
    assert_equal Shaka::TimingsComment::Run::NEWER, published.dig('timings_comment', 'error')
    assert_nil run.linked_text
  end
end

# A timings comment that would pass GitHub's limit is rendered again without wait times.
class TimingsCommentSizeTest < Minitest::Test
  def session(id, hour)
    { 'id' => id * 16, 'waits' => [["2026-10-18T#{hour}:00:00Z", "2026-10-18T#{hour}:05:00Z"]], 'between_turns' => [] }
  end

  def test_a_comment_past_the_limit_is_rendered_again_with_totals_only
    timeline = { 'agent_time' => [session('b', '09'), session('a', '08')] }
    bare = Shaka::AgentTime.hidden(timeline['agent_time'].map { |entry| entry.except('waits', 'between_turns') })

    kept = with_renderer(padded(Shaka::TimingsComment::LIMIT - bare.length - 1)) do
      Shaka::TimingsComment.fitted(timeline, 'UTC', &:length)
    end

    assert_equal bare, kept.lines.last
  end

  def test_the_whole_comment_body_is_measured
    run = Shaka::TimingsComment::Run.allocate
    run.instance_variable_set(:@identity, 'identity')

    assert_operator run.send(:measured, 'text'), :>, 12 # the text and identity alone
  end

  private

  def with_renderer(render)
    original = Shaka::TimingsDetails.method(:comment)
    Shaka::TimingsDetails.define_singleton_method(:comment, &render)
    yield
  ensure
    Shaka::TimingsDetails.define_singleton_method(:comment, original)
  end

  # Stands in for the renderer: fixed text, then the hidden agent-time line last, as the comment ends.
  def padded(size) = ->(given, _zone) { "#{'x' * size}\n#{Shaka::AgentTime.hidden(given['agent_time'])}" }
end
