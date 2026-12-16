# frozen_string_literal: true

# Proves the description command reads the risk level from this head's checkpoint, the trusted settings, and the
# changed files, as merge reads them, through the real command.

require_relative 'test_helper'
require_relative 'cli_opening_check_fakes'
require 'json'
require 'shaka/post_implementation/evidence'
require 'shaka/publication/risk_review'

class CliDescriptionRiskTest < Minitest::Test
  include CliOpeningCheckFakes

  COMMAND = SHAKA_COMMAND
  ROOT = File.expand_path('..', __dir__)
  SUMMARY = 'Adds an index.'
  HEAD = 'c' * 40
  EVIDENCE = Shaka::PostImplementationEvidence

  def description_content = super.merge(@linked || { 'checkpoint' => { 'head' => HEAD } })

  # The reviewer rated the change low. Its file sits in this repository's own merge_and_trust area, which the
  # packaged areas lack.
  CHANGED = 'skills/shaka/lib/shaka/seam.rb'

  def checkpoint_body
    assessment = Shaka::PostImplementationRisk.assess('low', {}, [CHANGED])
    section = Shaka::RiskReview.checkpoint_rating(assessment, ['Prints text only.'])
    "<!-- shaka:reply:post-implementation-ccccccc-abc12345 -->\n# Checkpoint\n\n#{section}\n\n" \
      "#{EVIDENCE.risk('low')}\n#{EVIDENCE.adequacy('adequate')}\n#{EVIDENCE.disposition('Merge')}\n" \
      "#{EVIDENCE.attestation(HEAD, 'ready')}"
  end

  def comments
    return @comments if @comments

    [{ 'id' => 1, 'created_at' => '2026-11-09T00:00:00Z', 'user' => { 'login' => 'agent' },
       'html_url' => 'https://github.com/owner/repo/pull/1#issuecomment-7', 'body' => checkpoint_body }]
  end

  def fake_gh
    <<~RUBY
      require 'json'
      raw = STDIN.read
      request = raw.strip.empty? ? {} : JSON.parse(raw)
      case ARGV[1]
      when 'user' then puts JSON.generate('login' => 'agent')
      when 'repos/owner/repo/pulls/1'
        if ARGV.include?('PATCH')
          File.write(File.join(ENV.fetch('HOME'), 'published.md'), request.fetch('body'))
          puts JSON.generate(request)
        else
          puts JSON.generate('body' => '', 'draft' => #{@draft == true}, 'head' => { 'sha' => '#{HEAD}' },
                             'base' => { 'sha' => '#{'b' * 40}' },
                             'changed_files' => 1, 'additions' => 5, 'deletions' => 0)
        end
      when %r{pulls/1/files} then puts JSON.generate([{ 'filename' => '#{CHANGED}', 'status' => 'modified' }])
      when %r{issues/1/comments} then puts #{JSON.generate(comments).inspect}
      when 'markdown' then puts JSON.generate('<table></table>' * 10)
      when 'graphql'
        references = { 'totalCount' => 0, 'nodes' => [] }
        puts JSON.generate('data' => { 'repository' => { 'pullRequest' => { 'closingIssuesReferences' => references } } })
      else abort "unexpected gh request: \#{ARGV.inspect}"
      end
    RUBY
  end

  def test_the_level_applies_the_repositorys_own_areas_from_trusted_settings
    Dir.mktmpdir do |dir|
      _output, error, status = run_description(dir, ref: true)

      assert_predicate status, :success?, error
      body = File.read(File.join(dir, 'published.md'))
      assert_includes body, '**Recommendation: Merge** · 🔴 **Risk: High** · '
      assert_includes body, "`#{CHANGED}` matches the `merge_and_trust` high-risk rule."
      assert_includes body, '**The [checkpoint](https://github.com/owner/repo/pull/1#issuecomment-7) reviewer ' \
                            "rated it low:**\n\n> - Prints text only."
    end
  end

  def test_before_the_checkpoint_publishes_the_level_reads_not_rated_yet
    @comments = []
    Dir.mktmpdir do |dir|
      _output, error, status = run_description(dir, ref: true)

      assert_predicate status, :success?, error
      body = File.read(File.join(dir, 'published.md'))
      assert_includes body, '**No recommendation yet** · ⚪ **Risk: not rated yet** · '
    end
  end

  def test_an_unrated_head_without_trusted_settings_still_reads_not_rated_yet
    @comments = []
    Dir.mktmpdir do |dir|
      _output, error, status = run_description(dir)

      assert_predicate status, :success?, error
      assert_includes File.read(File.join(dir, 'published.md')), '**Risk: not rated yet**'
    end
  end

  # Without the checkpoint object the command cannot look up this head's rating, so a linked checkpoint
  # would otherwise publish as unrated.
  def test_a_linked_checkpoint_without_its_head_is_refused
    @linked = { 'post_implementation' => comments.first.fetch('html_url') }
    _output, error, status = Dir.mktmpdir { |dir| run_description(dir, ref: true) }
    refute_predicate status, :success?
    assert_includes error, 'supply checkpoint'
  end

  # The real command reads the draft flag from the pull it fetches, so a Merge checkpoint names the step first.
  def test_a_draft_does_not_lead_with_a_merge_recommendation
    @draft = true
    Dir.mktmpdir do |dir|
      _output, error, status = run_description(dir, ref: true)

      assert_predicate status, :success?, error
      body = File.read(File.join(dir, 'published.md'))
      assert_includes body, '**Draft: mark it ready for review before merging** · '
      refute_includes body, 'Recommendation: Merge'
    end
  end

  # The packaged areas lack the repository's merge_and_trust area, so without its settings the level is the
  # packaged one, and the section says which areas it checked.
  def test_without_trusted_settings_the_level_uses_the_default_areas
    Dir.mktmpdir do |dir|
      _output, error, status = run_description(dir)

      assert_predicate status, :success?, error
      body = File.read(File.join(dir, 'published.md'))
      assert_includes body, '**Recommendation: Merge** · 🟢 **Risk: Low** · '
      assert_includes body, Shaka::RiskReview::DEFAULT_AREAS
    end
  end
end
