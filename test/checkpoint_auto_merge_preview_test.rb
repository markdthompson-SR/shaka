# frozen_string_literal: true

require_relative 'post_implementation_publication_test'
require_relative 'repository_fixture'

# Answers the size and changed-file reads the preview makes beside the checkpoint's own.
class PreviewGitHub < PostImplementationPublicationFixture::GitHub
  attr_accessor :files, :changed_files, :labels

  def snapshot
    names = labels || []
    super.merge('changedFiles' => files.length, 'additions' => 40, 'deletions' => 10,
                'labels' => { 'totalCount' => names.length, 'nodes' => names.map { |name| { 'name' => name } } })
  end

  def api(path, **)
    pull = super
    path.end_with?('/pulls/1') ? pull.merge('changed_files' => changed_files || files.length) : pull
  end

  def api_list(path)
    return files.map { |name| { 'filename' => name } } if path.include?('/pulls/1/files')

    super
  end
end

# Publishes a checkpoint under the given merge settings and changed files, and returns its body.
module AutoMergePreviewFixture
  include PostImplementationPublicationFixture
  include RepositoryConfigTestHelpers

  # report takes the verdict: or rating: to publish; client sets PreviewGitHub's changed_files or labels.
  def body_for(files, merge: { 'preference' => 'ask' }, settings: {}, report: {}, **client)
    with_repository(settings.merge('merge' => merge)) do |root|
      trust!(root)
      with_result do |result, path|
        revise(result, **report)
        github = preview_github(files, client)
        publish_at(root, result, path, github)
        return github.bodies.first.first
      end
    end
  end

  def preview_github(files, client)
    github = PreviewGitHub.new('a' * 40).tap { |preview| preview.files = files }
    client.each { |key, value| github.public_send("#{key}=", value) }
    github
  end

  def revise(result, verdict: nil, rating: nil)
    report = JSON.parse(File.read(result['report']))
    report['verification_adequacy'] = ADEQUACY.merge('verdict' => verdict) if verdict
    report['risk'] = RISK.merge('rating' => rating) if rating
    File.write(result['report'], JSON.generate(report))
  end

  def trust!(root)
    system('git', '-C', root, 'init', '--quiet', exception: true)
    system('git', '-C', root, 'add', '.', exception: true)
    system('git', '-C', root, '-c', 'user.name=Test', '-c', 'user.email=test@example.com',
           'commit', '--quiet', '-m', 'trusted', exception: true)
  end

  def publish_at(root, result, path, github)
    File.write(path, JSON.generate(result))
    arguments = ['publish', 'example/test', '1', '--content-file', path, '--squash-message', message_file(path),
                 '--root', root, '--ref', 'HEAD']
    capture_io { assert_equal 0, Shaka::PostImplementation.run(arguments, github:) }
  end
end

# A ready checkpoint on Ask folds additional reasons Auto would hold the PR.
class CheckpointAutoMergePreviewTest < Minitest::Test
  include AutoMergePreviewFixture

  MIGRATION = 'db/migrate/1_add_index.rb'
  PREVIEW = '<summary>What automatic merging would do</summary>'

  def test_a_verdict_that_stops_auto_hands_the_pr_back
    assert_includes body_for(%w[lib/fix.rb], report: { verdict: 'cannot judge' }),
                    'The reviewer could not judge the verification.'
    assert_includes body_for(%w[lib/fix.rb], report: { verdict: 'inadequate' }),
                    'The reviewer found the verification inadequate.'
    refute_includes body_for(%w[lib/fix.rb], report: { verdict: 'adequate with named gaps' }), PREVIEW
  end

  def test_omits_the_preview_and_limit_line_when_there_are_no_additional_holds
    body = body_for(%w[lib/fix.rb test/fix_test.rb README.md])
    refute_includes body, PREVIEW
    refute_includes body, 'automatic merge risk limit'
  end

  # The fixture's reviewer rates low; the changed files can raise it.
  def test_the_risk_rating_comes_from_the_reviewer_and_high_risk_areas
    assert_includes body_for(%w[lib/fix.rb]), "**Risk:** Low.\n"
    migration = body_for(['lib/fix.rb', MIGRATION])
    assert_includes migration, "**Risk:** High. `#{MIGRATION}` matches the `database` high-risk rule."
    refute_includes migration, 'The risk rating above'
    assert_includes body_for([MIGRATION], settings: { 'high_risk_areas' => { 'database' => [] } }), '**Risk:** Low.'
  end

  def test_risk_alone_does_not_add_an_automatic_merge_preview
    [body_for(['lib/fix.rb', MIGRATION]), body_for(%w[lib/fix.rb], report: { rating: 'medium' })].each do |body|
      refute_includes body, PREVIEW
      refute_includes body, 'automatic merge risk limit'
    end
  end

  def test_reports_a_hold_label_whatever_the_files
    assert_includes body_for(%w[lib/fix.rb], labels: %w[bug Hold]),
                    'A hold label blocks automatic merging.'
    assert_includes body_for(%w[README.md], labels: ['hold']),
                    'A hold label blocks automatic merging.'
  end

  def test_counts_merge_limits
    files = (1..30).map { |n| "lib/f#{n}.rb" }

    assert_includes body_for(files), 'This PR exceeds `merge.limits` (changed_files 30 > 29).'
  end

  def test_reports_a_configured_hold_without_rendering_label_markup
    label = "a#{'`' * 30}#{'&' * 10} **x**"
    merge = { 'preference' => 'ask', 'hold_labels' => [label] }
    body = body_for(%w[lib/fix.rb], merge:, labels: [label])

    assert_includes body, "A hold label blocks automatic merging. Check the PR's labels."
    refute_includes body, label
  end

  def test_the_disclosure_shows_the_size_hold_without_repeating_risk
    files = [*(1..29).map { |n| "lib/f#{n}.rb" }, MIGRATION]

    body = body_for(files)
    assert_includes body, "#{PREVIEW}\n\n- This PR exceeds `merge.limits` (changed_files 30 > 29)."
    refute_includes body, 'exceeds the configured low risk limit'
  end

  def test_an_unreadable_file_list_is_named_plainly
    body = body_for(%w[lib/fix.rb], changed_files: 2)
    assert_includes body, Shaka::PostImplementationRisk::UNREAD_FILES
    refute_includes body, PREVIEW
  end

  def test_no_preview_under_auto
    refute_includes body_for(%w[lib/fix.rb], merge: { 'preference' => 'auto' }, labels: ['hold']), PREVIEW
  end

  def test_unreadable_settings_leave_the_preview_out_and_still_publish
    with_result do |result, path|
      github = PreviewGitHub.new('a' * 40)
      github.files = %w[lib/fix.rb]
      github.labels = ['hold']
      Dir.mktmpdir { |empty| publish_at(empty, result, path, github) }

      refute_includes github.bodies.first.first, PREVIEW
    end
  end
end
