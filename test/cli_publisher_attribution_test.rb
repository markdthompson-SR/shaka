# frozen_string_literal: true

require_relative 'publisher_attribution_test'
require_relative 'claude_publisher_attribution_test'
require_relative 'cli_opening_check_fakes'

# Runs `shaka description` or `shaka reply` against a fake GitHub and keeps what it would publish.
module CliPublicationRun
  COMMAND = SHAKA_COMMAND
  ROOT = File.expand_path('..', __dir__)
  REVIEW_URL = 'https://github.com/owner/repo/pull/1#issuecomment-9'
  REPLY_GH_CASES = <<~CODE.freeze
    when 'user' then puts JSON.generate('login' => 'author')
    when 'repos/owner/repo' then puts JSON.generate('visibility' => 'private')
    when %r{repos/owner/repo/issues/1/comments}
      if ARGV.include?('POST')
        # The timings comment posts after the description; only a reply is the publication under test.
        unless request.fetch('body').start_with?('<!-- shaka:timings -->')
          File.write(File.join(ENV.fetch('HOME'), 'published.md'), request.fetch('body'))
        end
        puts JSON.generate(request)
      else
        puts JSON.generate([{ 'id' => 9, 'html_url' => '#{REVIEW_URL}', 'body' => "# Review\\n",
                              'user' => { 'login' => 'claude[bot]' } }])
      end
  CODE

  private

  def run_publication(environment, command: 'description')
    Dir.mktmpdir do |dir|
      write_fake_commands(dir)
      file = File.join(dir, 'content.json')
      supplied = description_content
      supplied = supplied.slice('identity', 'summary').merge('reviews' => @reviews).compact if command == 'reply'
      File.write(file, JSON.generate(supplied))
      env = command_environment(environment, dir)
      result = invoke(env, file, command)
      yield dir, *result
    end
  end

  def invoke(env, file, command)
    flags = command == 'reply' ? ['--key', 'native-attribution'] : ['--root', ROOT]
    Open3.capture3(env, *COMMAND, command, 'owner/repo', '1', '--content-file', file, *flags)
  end

  def fake_gh
    super.sub('else abort', "#{REPLY_GH_CASES}else abort")
  end

  def command_environment(environment, dir)
    hosts = Shaka::PublisherAttribution::HOST_VARIABLES.to_h { |variable| [variable, nil] }
    hosts.merge(environment, 'PATH' => FakeCommand.path(dir), 'HOME' => dir)
  end
end

class CliPublisherAttributionTest < Minitest::Test
  include PublisherAttributionFixture
  include ClaudePublisherAttributionFixture
  include CliOpeningCheckFakes
  include CliPublicationRun

  SUMMARY = 'Missing attribution comes from the publisher session.'

  def test_description_publishes_native_header_and_provenance
    with_session(context) do |environment, _file|
      run_publication(environment) do |dir, output, error, status|
        assert_predicate status, :success?, "#{output}\n#{error}"
        body = File.read(File.join(dir, 'published.md'))
        assert_includes body, 'Codex · OpenAI · gpt-6.1-sol (configured) · medium'
        assert_includes body, '| Active model / effort | gpt-6.1-sol / medium |'
        refute_includes body, 'Served model unavailable in saved Codex logs.'
      end
    end
  end

  def test_claude_code_description_publishes_session_settings_without_a_note
    with_claude_session(prompt, response) do |environment, _file|
      @identity = claude_content.fetch('identity')
      run_publication(environment) do |dir, output, error, status|
        assert_predicate status, :success?, "#{output}\n#{error}"
        body = File.read(File.join(dir, 'published.md'))
        assert_match(/🤖 Claude Code · Anthropic · claude-opus-5-5 · medium - AI spend: \S+\n\nCheckpoint: /, body)
        assert_includes body, '| Active model / effort | claude-opus-5-5 / medium |'
      end
    end
  end

  def test_conflicting_identity_does_not_write_to_github
    with_session(context) do |environment, _file|
      @conflict = true
      run_publication(environment) do |dir, _output, error, status|
        refute_predicate status, :success?
        assert_includes error, 'conflicts with native publisher settings'
        refute_path_exists File.join(dir, 'published.md')
      end
    end
  end

  def test_reply_publishes_native_identity_without_routine_note
    with_session(context) do |environment, _file|
      run_publication(environment, command: 'reply') do |dir, _output, error, status|
        assert_predicate status, :success?, error
        body = File.read(File.join(dir, 'published.md'))
        assert_includes body, 'Codex · OpenAI · gpt-6.1-sol (configured) · medium'
        refute_includes body, 'Served model unavailable in saved Codex logs.'
      end
    end
  end

  def test_reply_preserves_missing_attribution_warning
    with_session(context('gpt-test', nil)) do |environment, _file|
      run_publication(environment, command: 'reply') do |dir, _output, error, status|
        assert_predicate status, :success?, error
        body = File.read(File.join(dir, 'published.md'))
        assert_includes body, 'Codex · OpenAI · gpt-test (configured) · UNKNOWN'
        assert_includes body, '_UNKNOWN effort: Codex current turn settings unavailable._'
        refute_includes body, 'Served model unavailable in saved Codex logs.'
      end
    end
  end

  private

  def description_content
    super.tap do |supplied|
      supplied['identity'] = @identity if @identity
      supplied['identity']['model'] = 'other-model' if @conflict
    end
  end
end

# On #1097 the published reply named the review before its identity line, so on the maintainer's
# own thread the agent's answer read as the maintainer's.
class CliReviewReplyOrderTest < Minitest::Test
  include PublisherAttributionFixture
  include CliOpeningCheckFakes
  include CliPublicationRun

  SUMMARY = 'Answered the review.'
  # The reply's own mark, its identity line, then the marked line naming the review.
  IDENTITY_FIRST = /\A<!--[^\n]*-->\n🤖 Codex · OpenAI[^\n]*\n\n<!--[^\n]*-->\n/
  OPENING = /#{IDENTITY_FIRST}Responded to the \[Review\]\(#{Regexp.escape(REVIEW_URL)}\) /

  def test_a_review_reply_publishes_its_identity_line_above_the_review
    @reviews = [REVIEW_URL]
    with_session(context) do |environment, _file|
      run_publication(environment, command: 'reply') do |dir, _output, error, status|
        assert_predicate status, :success?, error
        assert_match OPENING, File.read(File.join(dir, 'published.md'))
      end
    end
  end
end
