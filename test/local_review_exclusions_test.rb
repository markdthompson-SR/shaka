# frozen_string_literal: true

require_relative 'local_review_test'
require_relative 'openrouter_fixture'
require 'shaka/local_review'
require 'shaka/configuration/settings_preview'

module LocalReviewExclusionAssertions
  SECRET = 'config/secret.txt'
  CANARY = 'FAKE-CANARY-7d1f'
  PREVIEW = { '.agents/shaka/config.yml' => YAML.dump(
    'version' => 1, 'merge' => { 'preference' => 'ask' },
    'review' => { 'required' => 'none', 'local_excluded_paths' => ['example.txt'] }
  ) }.freeze

  private

  def assert_hidden(result, trace, checkout, bin)
    assert_equal 'completed', result['status'], result['reason']
    assert_nothing_leaked(result, trace, bin)
    refute_includes trace['prompt'], File.realpath(checkout)
    assert_includes trace['prompt'], '+new_call'
    assert_equal "new_call\n", trace['files']['caller.rb']
    refute_includes trace['files'].keys, SECRET
  end

  def assert_nothing_leaked(result, trace, bin)
    kept = [result['report'], *Dir.glob(File.join(bin, 'ledger*'))].select { |path| File.file?(path) }
    assert_operator kept.size, :>, 1
    refute_includes [result.to_json, trace.to_json, *kept.map { |path| File.read(path) }].join, CANARY
  end

  def assert_refused(result, trace, reason)
    assert_equal 'setup_failure', result['failure_stage']
    refute result['attempted']
    assert_nil trace, 'the reviewer was launched'
    assert_includes result['reason'], reason
    refute_includes result.to_json, CANARY
  end

  def team_exclusions_commit(checkout, base, paths)
    branch = git!(checkout, 'symbolic-ref', '--short', 'HEAD').strip
    git!(checkout, 'checkout', '-q', '--detach', base)
    cfg = { 'version' => 1, 'merge' => { 'preference' => 'ask' },
            'review' => { 'required' => 'none', 'local_excluded_paths' => paths } }
    commit_all!(checkout, '.agents/shaka/config.yml' => YAML.dump(cfg)).tap do
      git!(checkout, 'checkout', '-q', branch)
    end
  end

  def start_preview(checkout)
    commands = File.join(checkout, '.agents/shaka/bin')
    FileUtils.mkdir_p(commands)
    %w[setup validate test].each { |name| write_executable(commands, name, "#!/bin/sh\n") }
    base = commit_all!(checkout, 'caller.rb' => "old_call\n")
    head = commit_all!(checkout, PREVIEW.merge('caller.rb' => "new_call\n"))
    Shaka::Configuration::SettingsPreview.new(root: checkout).start(head)
    [base, head]
  end

  def bind_result(checkout, ref, head, bin, result)
    file = File.join(bin, 'result.json')
    File.write(file, JSON.generate(result))
    out, = Open3.capture3(*LocalReviewCodexTest::COMMAND, 'evidence', 'bind', '--root', checkout,
                          '--ref', ref, '--repository', 'shakacode/shaka', '--result', file, '--head', head)
    JSON.parse(out).fetch('status')
  end
end

# Builds a synthetic repository whose trusted settings exclude a tracked file holding a fake value.
module LocalReviewExclusionFixture
  include LocalReviewFixture
  include LocalReviewExclusionAssertions

  COMMAND = LocalReviewCodexTest::COMMAND
  CHECKPOINT_CONTENT = {
    summary: 'Calls the new method.',
    intent: { why: 'The old call fails.', scope: 'One caller.', safe_because: 'A test covers it.',
              user_impact: 'None expected.' },
    verification: { checks: ['`caller_test` passes.'], not_verified: 'Nothing.' },
    checkpoint: { audience: 'Maintainers', repair_history: 'None' }
  }.freeze

  private

  # `links` maps a trusted symlink to its target.
  def with_exclusions(paths: [SECRET], linked: false, change: {}, review: {}, links: {})
    with_repository do |root, _base, _head, bin|
      settings = { 'version' => 1, 'merge' => { 'preference' => 'ask' },
                   'review' => { 'required' => 'none', 'local_excluded_paths' => paths, **review } }
      write(root, '.agents/shaka/config.yml', YAML.dump(settings))
      write(root, SECRET, "password: #{CANARY}\n" * 4)
      links.each { |path, target| link(root, path, target) }
      base = commit_all!(root, 'caller.rb' => "old_call\n")
      head = commit_all!(root, 'caller.rb' => "new_call\n", **change)
      yield checkout(root, bin, linked), base, head, bin
    end
  end

  def checkout(root, bin, linked)
    return root unless linked

    File.join(bin, 'linked').tap { |path| git!(root, 'worktree', 'add', '--detach', path) }
  end

  # A nil value deletes the file.
  def commit_all!(root, files)
    files.each { |path, text| text ? write(root, path, text) : File.unlink(File.join(root, path)) }
    git!(root, 'add', '-A')
    git!(root, '-c', 'user.name=Test', '-c', 'user.email=test@example.com', 'commit', '-m', 'files')
    git!(root, 'rev-parse', 'HEAD').strip
  end

  def write(root, path, text)
    target = File.join(root, path)
    FileUtils.mkdir_p(File.dirname(target))
    File.write(target, text)
  end

  def link(root, path, target)
    FileUtils.mkdir_p(File.dirname(File.join(root, path)))
    File.symlink(target, File.join(root, path))
  end

  # `opened` is what the fake sandbox says it could open; 0 is the export.
  def fake_reviewers(bin, head, opened: "0\n")
    write(bin, '.codex/auth.json', '{}')
    write_executable(bin, 'codex', fake_reviewer(<<~RUBY))
      (print #{opened.inspect}; exit) if ARGV.first == 'sandbox'
      record(ENV.fetch('SHAKA_REVIEW_COMMIT_DIR'))
      File.write(ARGV.fetch(ARGV.index('-o') + 1), "#{attested(head, 'openai/codex EFFORT UNKNOWN')}")
    RUBY
    write_executable(bin, 'claude', fake_reviewer(<<~RUBY))
      record(ARGV.fetch(ARGV.index('--add-dir') + 1))
      puts JSON.generate({ is_error: false, result: "#{attested(head, 'anthropic/claude EFFORT medium')}" })
    RUBY
  end

  def attested(head, reviewer) = "no findings\\nREVIEWED #{head} BY #{reviewer} FINDINGS 0"

  # Records everything the reviewer receives: arguments, prompt, and each exported file.
  def fake_reviewer(body)
    <<~RUBY
      #!/usr/bin/env ruby
      require 'json'
      def record(export)
        paths = Dir.glob('**/*', File::FNM_DOTMATCH, base: export).select { |path| File.file?(File.join(export, path)) }
        files = paths.to_h { |path| [path, File.read(File.join(export, path))] }
        File.write(ENV.fetch('REVIEW_TRACE'), JSON.generate({ args: ARGV, prompt: STDIN.read, files: }))
      end
      #{body}
    RUBY
  end

  # Passes the base as the trusted commit unless told otherwise.
  def review(checkout, base, head, bin, **options)
    trace = File.join(bin, 'trace.json')
    defaults = { env: { 'REVIEW_TRACE' => trace }, ledger: File.join(bin, 'ledger.json'), criteria_ref: base }
    output, = run_review(checkout, base, head, bin, defaults.merge(options))
    @artifacts = JSON.parse(output)
    [@artifacts, (JSON.parse(File.read(trace)) if File.exist?(trace))]
  end

  # Returns the checkpoint's result and what its reviewer received, nil when none was launched.
  def checkpoint(checkout, base, head, bin, **options)
    File.write(content = "#{bin}/content.json", JSON.generate(CHECKPOINT_CONTENT))
    trace = "#{bin}/trace.json"
    env = { 'PATH' => "#{bin}:#{ENV.fetch('PATH')}", 'HOME' => bin, 'REVIEW_TRACE' => trace }
          .merge(options.fetch(:env, {}))
    output, = Open3.capture3(env, *COMMAND, 'post-implementation', 'run', '--root', checkout, '--base', base,
                             '--head', head, '--ref', base, '--content-file', content,
                             '--reviewer', options.fetch(:reviewer, 'anthropic/claude'),
                             *(options[:model] ? ['--model', options[:model]] : []))
    @artifacts = JSON.parse(output)
    [@artifacts, (JSON.parse(File.read(trace)) if File.exist?(trace))]
  end

  # A valid report that never mentions the excluded change.
  def checkpoint_reviewer(bin, head)
    json = JSON.generate({ head:, conclusion: 'Proceed', reasons: ['Useful.'], concerns: [], alternative: 'None.',
                           verification_adequacy: ADEQUACY, risk: RISK })
    write(bin, '.codex/auth.json', '{}')
    write_executable(bin, 'claude', fake_reviewer("record(ARGV[ARGV.index('--add-dir') + 1])\n" \
                                                  "puts JSON.generate({ is_error: false, result: #{json.dump} })"))
    write_executable(bin, 'codex', fake_reviewer("(print \"0\\n\"; exit) if ARGV.first == 'sandbox'\n" \
                                                 "record(ENV.fetch('SHAKA_REVIEW_COMMIT_DIR'))\n" \
                                                 "File.write(ARGV[ARGV.index('-o') + 1], #{json.dump})"))
  end

  def teardown = cleanup_artifacts(@artifacts)
end

# Break caught: a reviewer receives an excluded file's contents through the diff, prompt, export, or a kept log.
class LocalReviewExclusionsTest < Minitest::Test
  include LocalReviewExclusionFixture

  [false, true].product([false, true], %w[claude codex]).each do |linked, modified, reviewer|
    name = [reviewer, linked ? 'linked_worktree' : 'standalone', modified ? 'modified' : 'unchanged'].join('_')
    define_method("test_#{name}_exclusion_holds") do
      change = modified ? { SECRET => "password: #{CANARY}-rotated\n" } : {}
      with_exclusions(linked:, change:) do |checkout, base, head, bin|
        fake_reviewers(bin, head)
        result, trace = review(checkout, base, head, bin, reviewer:)
        assert_hidden(result, trace, checkout, bin)
        assert_equal modified, result['coverage'].include?('Coverage gap: this change edits excluded files')
      end
    end
  end

  def test_claude_gets_only_file_tools
    with_exclusions do |checkout, base, head, bin|
      fake_reviewers(bin, head)
      _, trace = review(checkout, base, head, bin, reviewer: 'claude')
      assert_includes trace['args'].each_cons(2), ['--tools', 'Read,Grep,Glob']
    end
  end

  def test_codex_launches_with_the_checked_profile
    with_exclusions do |checkout, base, head, bin|
      fake_reviewers(bin, head)
      arguments = review(checkout, base, head, bin).last['args']
      assert_includes arguments, 'default_permissions="shaka-local-review"'
      refute_includes arguments, 'read-only'
      assert_includes arguments.join, "#{File.realpath(checkout).to_json}=\"deny\""
    end
  end

  # Break caught: the change under review drops the exclusion that protects the file it edits.
  def test_the_change_cannot_remove_an_exclusion
    change = { '.agents/shaka/config.yml' => "review: {}\n", SECRET => "password: #{CANARY}-new\n" }
    with_exclusions(change:) do |checkout, base, head, bin|
      fake_reviewers(bin, head)
      result, trace = review(checkout, base, head, bin, reviewer: 'claude')
      assert_hidden(result, trace, checkout, bin)
    end
  end

  def test_a_directory_covers_its_files_and_a_misspelled_path_is_reported
    change = { SECRET => "password: #{CANARY}-rotated\n" }
    with_exclusions(paths: %w[config confg/secret.txt], change:) do |checkout, base, head, bin|
      fake_reviewers(bin, head)
      result, trace = review(checkout, base, head, bin, reviewer: 'claude')
      assert_hidden(result, trace, checkout, bin)
      assert_includes result['coverage'], 'excluded files no reviewer saw, under "config".'
      assert_includes result['coverage'], 'match no tracked file, so they protect nothing: "confg/secret.txt"'
    end
  end

  # Break caught: copying one excluded file to another excluded path reports the unchanged source as edited,
  # or an empty excluded file pairs with a new empty file outside exclusions and stops the review.
  def test_copying_between_excluded_paths_reports_only_the_destination
    with_exclusions(paths: [SECRET, 'config/copy.txt', 'config/.gitkeep']) do |checkout, _base, _head, bin|
      base = commit_all!(checkout, 'config/.gitkeep' => '', 'caller.rb' => "old_call\n")
      head = commit_all!(checkout, 'caller.rb' => "new_call\n", 'config/copy.txt' => "password: #{CANARY}\n" * 4,
                                   'pkg/__init__.py' => '')
      fake_reviewers(bin, head)
      result, trace = review(checkout, base, head, bin, reviewer: 'claude')
      assert_hidden(result, trace, checkout, bin)
      assert_includes result['coverage'], 'no reviewer saw, under "config/copy.txt".'
      refute_includes trace['prompt'], "edits files under [#{SECRET.inspect}"
    end
  end

  # Break caught: a name Git reads as pathspec syntax hides a typo, or fails under GIT_*_PATHSPECS env vars.
  def test_names_that_look_like_git_pathspecs_are_literal
    tracked = ':(odd)name.txt'
    with_exclusions(paths: [SECRET, ':', tracked], change: { tracked => CANARY }) do |checkout, base, head, bin|
      fake_reviewers(bin, head)
      %w[GIT_LITERAL_PATHSPECS GIT_GLOB_PATHSPECS GIT_ICASE_PATHSPECS].each do |var|
        env = { 'REVIEW_TRACE' => File.join(bin, 'trace.json'), var => '1' }
        result, trace = review(checkout, base, head, bin, reviewer: 'claude', env:, ledger: "#{bin}/ledger-#{var}.json")
        assert_hidden(result, trace, checkout, bin)
        assert_includes result['coverage'], "under #{tracked.inspect}. Excluded paths that match no tracked file"
      end
    end
  end

  # Break caught: only code review honors the list, and the finished-result checkpoint sends the file.
  %w[anthropic/claude openai/codex].each do |reviewer|
    define_method("test_the_checkpoint_leaves_out_the_same_files_for_#{reviewer.tr('/', '_')}") do
      with_exclusions(change: { SECRET => "password: #{CANARY}-rotated\n" }) do |checkout, base, head, bin|
        checkpoint_reviewer(bin, head)
        result, trace = checkpoint(checkout, base, head, bin, reviewer:)
        assert result['ready'], result.to_json
        refute_includes [result, trace].to_json, CANARY
        assert_includes trace['prompt'], '+new_call'
        assert_includes trace['prompt'], 'This change also edits files under ["config/secret.txt"]'
        refute_includes trace['files'].keys, SECRET
      end
    end
  end

  # Break caught: a ready checkpoint says nothing about an excluded edit its reviewer did not mention.
  def test_a_ready_checkpoint_records_the_coverage_gap
    with_exclusions(change: { SECRET => "password: #{CANARY}-rotated\n" }) do |checkout, base, head, bin|
      checkpoint_reviewer(bin, head)
      result, = checkpoint(checkout, base, head, bin)
      assert result['ready'], result.to_json
      assert_includes result['excluded_files'], 'excluded files no reviewer saw, under "config/secret.txt".'
    end
  end
end

# Break caught: using the setting breaks, or leaks through, the other ways settings reach a review.
class LocalReviewExclusionSettingsTest < Minitest::Test
  include LocalReviewExclusionFixture

  # Break caught: a private preview drops a team exclusion in reviews or configure settings, or publishes private paths.
  def test_a_settings_preview_adds_private_entries_and_drops_none
    with_exclusions do |checkout, _base, _head, bin|
      base, head = start_preview(checkout)
      fake_reviewers(bin, head)
      result, trace = review(checkout, base, head, bin, reviewer: 'claude')
      assert_hidden(result, trace, checkout, bin)
      refute_includes trace['files'].keys, 'example.txt'
      assert_includes result['coverage'], '2 named in private settings'
      refute_includes result['coverage'], 'example.txt'
      assert_equal [SECRET, 'example.txt'], effective_excluded_paths(checkout, base)
    end
  end

  # Break caught: a list in individual settings is ignored, or lost when a change makes those settings unloadable.
  def test_a_list_in_individual_settings_is_refused_even_when_those_settings_cannot_load
    with_repository do |root, base, head, bin|
      File.write(File.join(root, '.git/info/exclude'), "\n/.agents/shaka/\n", mode: 'a')
      fake_reviewers(bin, head)
      ["review:\n  local_excluded_paths: [\n",
       %(# \u2013\n"review": {"local_excluded\\x5Fpaths": ["a/*"]}\n)].each do |settings|
        write(root, '.agents/shaka/config.yml', settings)
        assert_refused(*review(root, base, head, bin, env: { 'LC_ALL' => 'C' }), 'works only in team settings')
      end
    end
  end

  # Break caught: individual settings without the key stop a review (even past 256 KiB), or a key past 256 KiB passes.
  def test_individual_settings_without_the_key_allow_a_review_even_when_large
    with_repository do |root, base, head, bin|
      File.write(File.join(root, '.git/info/exclude'), "\n/.agents/shaka/\n", mode: 'a')
      fake_reviewers(bin, head)
      padding = "#{'#' * 262_144}\n"
      write(root, '.agents/shaka/config.yml', "#{padding}review: {local_excluded_paths: []}\n")
      assert_refused(*review(root, base, head, bin), 'works only in team settings')
      write(root, '.agents/shaka/config.yml', "#{padding}note: local_excluded_paths\n")
      assert_equal 'completed', review(root, base, head, bin, reviewer: 'claude').first['status']
    end
  end

  # Break caught: settings the change itself tracks, reached through a tracked link, stop its own review.
  def test_tracked_settings_behind_a_tracked_link_do_not_stop_the_review
    with_repository do |root, base, _head, bin|
      link(root, '.agents/shaka', '../kept')
      head = commit_all!(root, 'kept/config.yml' => "review: {local_excluded_paths: []}\n")
      fake_reviewers(bin, head)
      assert_equal 'completed', review(root, base, head, bin, reviewer: 'claude').first['status']
    end
  end

  # Break caught: following a link to allowed instructions stops working once the setting is used.
  def test_linked_instructions_outside_the_exclusions_still_load
    links = { '.agents/shaka/instructions/review.md' => '../../../example.txt' }
    with_exclusions(links:) do |checkout, base, head, bin|
      fake_reviewers(bin, head)
      result, trace = review(checkout, base, head, bin, reviewer: 'claude')
      assert_hidden(result, trace, checkout, bin)
      assert_includes trace['prompt'], "FROM #{base}:.agents/shaka/instructions/review.md"
    end
  end

  # Break caught: a team exclusion change is invisible to a preview's ledger check or evidence bind.
  def test_preview_ledger_rereviews_when_team_exclusions_change
    with_exclusions do |checkout, _base, _head, bin|
      base, head = start_preview(checkout)
      team2 = team_exclusions_commit(checkout, base, [SECRET, 'extra.txt'])
      fake_reviewers(bin, head)
      first = preview_review(checkout, base, head, bin, base)
      assert_equal 'bound', bind_result(checkout, base, head, bin, first)
      assert_equal 'superseded', bind_result(checkout, team2, head, bin, first)
      assert_includes preview_review(checkout, base, head, bin, base)['reason'], 'already reviewed'
      assert_includes preview_review(checkout, base, head, bin, team2)['coverage'], '3 named in private settings'
    end
  end

  private

  def preview_review(checkout, base, head, bin, ref)
    review(checkout, base, head, bin, reviewer: 'claude', criteria_ref: ref, settings_ref: ref,
                                      repository: 'shakacode/shaka').first
  end

  def effective_excluded_paths(checkout, base)
    env = { 'GIT_ICASE_PATHSPECS' => '1', 'GIT_GLOB_PATHSPECS' => '1' }
    report, err, status = Open3.capture3(env, *COMMAND, 'configure', 'settings', '--root', checkout, '--ref', base)
    assert_predicate status, :success?, err
    JSON.parse(report).fetch('settings').find { |item| item['key'] == 'review.local_excluded_paths' }.fetch('effective')
  end
end

# Break caught: the request that leaves this machine for OpenRouter carries the excluded file or the checkout path.
class LocalReviewExclusionOpenrouterTest < Minitest::Test
  include LocalReviewExclusionFixture
  include OpenrouterFixture

  def test_the_request_holds_the_allowed_diff_only
    with_exclusions(change: { SECRET => "password: #{CANARY}-rotated\n" }) do |checkout, base, head, _bin|
      prompt = requested_prompt(checkout, base, head)
      assert_includes prompt, '+new_call'
      refute_includes prompt, CANARY
      refute_includes prompt, File.realpath(checkout)
    end
  end

  private

  def requested_prompt(root, base, head)
    prompt = nil
    arguments = { root:, base:, head:, reviewer: 'openrouter', model: MODEL, effort: 'high', 'criteria-ref': base }
    request = ->(text, **) { completion(head).tap { prompt = text } }
    output, = with_key do
      with_request(request) do
        capture_io { Shaka::LocalReview.run(['run', *arguments.flat_map { |key, value| ["--#{key}", value] }]) }
      end
    end
    @artifacts = JSON.parse(output)
    prompt
  end
end

# Break caught: a review starts although Shaka cannot keep the excluded files from that reviewer.
class LocalReviewExclusionRefusalTest < Minitest::Test
  include LocalReviewExclusionFixture

  def test_a_reviewer_without_a_known_boundary_is_refused
    with_exclusions do |checkout, base, head, bin|
      fake_grok(bin, head)
      assert_refused(*review(checkout, base, head, bin, reviewer: 'grok', model: 'grok-4'),
                     'from xai/grok. Choose claude, codex, or openrouter.')
      assert_refused(*checkpoint(checkout, base, head, bin, reviewer: 'xai/grok', model: 'grok-4'),
                     'from xai/grok. Choose anthropic/claude or openai/codex.')
      shown, = Open3.capture3(*COMMAND, 'prompt', 'show', 'review', '--root', checkout,
                              '--ref', base, '--reviewer', 'grok')
      assert_includes shown, 'Shaka will refuse to launch xai/grok'
    end
  end

  { "0\n1\n" => 'can read the checkout', '' => 'could not read the source export', "x\n" => 'unexpected output' }
    .each do |opened, reason|
      define_method("test_codex_is_refused_when_its_sandbox_#{reason.tr(' ', '_')}") do
        with_exclusions do |checkout, base, head, bin|
          fake_reviewers(bin, head, opened:)
          assert_refused(*review(checkout, base, head, bin), reason)
        end
      end
    end

  # Break caught: an old or stacked base misses a newer exclusion, and the review runs without it.
  def test_a_review_without_a_trusted_commit_or_codex_permission_profiles_is_refused
    with_exclusions do |checkout, base, head, bin|
      fake_reviewers(bin, head)
      assert_refused(*review(checkout, base, head, bin, criteria_ref: nil), '--criteria-ref must be the full')
      write_executable(bin, 'codex', "#!/bin/sh\necho 'unexpected argument -P' >&2\nexit 2\n")
      assert_refused(*review(checkout, base, head, bin), 'sandbox check failed: unexpected argument -P')
    end
  end

  # Break caught: moving or copying the excluded file puts its contents in the diff under another name.
  { 'moved' => { SECRET => nil }, 'copied' => {} }.each do |name, removal|
    define_method("test_an_excluded_file_#{name}_to_another_path_is_refused") do
      contents = "#{"password: #{CANARY}\n" * 4}edited\n"
      with_exclusions(change: { 'notes.txt' => contents, **removal }) do |checkout, base, head, bin|
        fake_reviewers(bin, head)
        assert_refused(*review(checkout, base, head, bin, reviewer: 'claude'), 'moves or copies a file')
      end
    end
  end

  # Break caught: moving an excluded file over a tracked file (large, short, or similar) hides it as a modification.
  def test_moving_an_excluded_file_over_a_tracked_file_is_refused
    template = (1..20).map { |i| "key_#{i}: placeholder_value_#{i}\n" }.join
    assert_overwrite_refused("password: #{CANARY} #{'x' * 30}\n" * 10, "ordinary line of text\n" * 25)
    assert_overwrite_refused("token=#{CANARY}\n", "hi\n", also_checkpoint: true)
    assert_overwrite_refused(template.sub('placeholder_value_1', CANARY), template)
  end

  def test_an_excluded_instruction_file_is_refused
    with_exclusions(paths: ['AGENTS.md']) do |checkout, base, head, bin|
      fake_reviewers(bin, head)
      result = review(checkout, base, head, bin, reviewer: 'claude')
      assert_refused(*result, 'AGENTS.md holds review instructions')
    end
  end

  # Break caught: instructions linked to an excluded file put its contents in the prompt.
  { 'custom' => ['.agents/shaka/instructions/review.md', {}],
    'replacement' => ['.agents/prompt.md', { 'replacement_prompt_file' => '.agents/prompt.md' }] }
    .each do |name, (path, review)|
      define_method("test_#{name}_instructions_linked_to_an_excluded_file_are_refused") do
        links = { path => "#{'../' * path.count('/')}#{SECRET}" }
        with_exclusions(review:, links:) do |checkout, base, head, bin|
          fake_reviewers(bin, head)
          result = review(checkout, base, head, bin, reviewer: 'claude')
          assert_refused(*result, "#{SECRET} holds review instructions")
        end
      end
    end

  def test_checkpoint_instructions_linked_to_an_excluded_file_are_refused
    links = { '.agents/shaka/instructions/checkpoint.md' => "../../../#{SECRET}" }
    with_exclusions(links:) do |checkout, base, head, bin|
      checkpoint_reviewer(bin, head)
      assert_refused(*checkpoint(checkout, base, head, bin), "#{SECRET} holds review instructions")
    end
  end

  # Break caught: seam check accepts a list that every later review refuses.
  def test_settings_validation_refuses_a_malformed_list
    settings = { 'version' => 1, 'review' => { 'required' => 'none', 'local_excluded_paths' => ['/etc/x'] },
                 'merge' => { 'preference' => 'ask' } }
    error = assert_raises(Shaka::Error) do
      Shaka::RepositoryConfig.load(root: File.expand_path('..', __dir__), source: YAML.dump(settings),
                                   available_commands: [])
    end
    assert_includes error.message, 'review.local_excluded_paths entries'
  end

  def test_malformed_entries_are_refused
    ['config/secret.txt', [nil], ['/etc/x'], ['../x'], ['config/'], ['config/*.yml'], ['']].each do |value|
      assert_raises(Shaka::Error, value.inspect) { Shaka::RepositoryConfig::ExcludedPaths.from('local_excluded_paths' => value) }
    end
    assert_equal ['app/[id].ts'], Shaka::RepositoryConfig::ExcludedPaths.from('local_excluded_paths' => ['app/[id].ts'])
  end

  private

  def assert_overwrite_refused(secret, existing, also_checkpoint: false)
    with_exclusions do |checkout, _base, _head, bin|
      base = commit_all!(checkout, SECRET => secret, 'notes.txt' => existing)
      head = commit_all!(checkout, 'notes.txt' => secret, SECRET => nil)
      fake_reviewers(bin, head)
      assert_refused(*review(checkout, base, head, bin, reviewer: 'claude'), 'moves or copies a file')
      assert_refused(*checkpoint(checkout, base, head, bin), 'moves or copies a file') if also_checkpoint
    end
  end
end

# Runs the installed Codex sandbox, without a model, against fake files in the places a checkout can live.
class LocalReviewCodexSandboxTest < Minitest::Test
  include LocalReviewExclusionFixture

  # Break caught: Codex starts from a home inside the checkout or links an auth.json that resolves into it.
  def test_codex_is_refused_when_it_would_start_from_the_users_home
    with_exclusions(paths: ['home/AGENTS.md', SECRET], change: { 'home/AGENTS.md' => CANARY }) do |dir, base, head, bin|
      fake_reviewers(bin, head)
      assert_refused(*review(dir, base, head, bin, env: codex_env(bin, "#{dir}/home")), 'no auth.json sign-in file')
      link(bin, 'linked-codex/auth.json', File.join(dir, SECRET))
      overlap = codex_env(bin, "#{bin}/linked-codex")
      assert_refused(*review(dir, base, head, bin, env: overlap), 'resolves inside the checkout')
      assert_refused(*checkpoint(dir, base, head, bin, reviewer: 'openai/codex', env: overlap),
                     'resolves inside the checkout')
    end
  end

  # Break caught: a stale registered worktree folder causes ENOENT in the Codex sign-in overlap check.
  def test_codex_allows_review_when_a_registered_sibling_worktree_is_missing
    with_exclusions do |checkout, base, head, bin|
      stale = File.join(bin, 'gone-worktree')
      git!(checkout, 'worktree', 'add', '--detach', stale)
      FileUtils.rm_rf(stale)
      fake_reviewers(bin, head)
      result, trace = review(checkout, base, head, bin)
      assert_hidden(result, trace, checkout, bin)
    end
  end

  # Break caught: an unreadable team settings blob during a preview drops team exclusions or breaks JSON.
  def test_unreadable_team_contract_blob_refuses_preview_review_and_checkpoint
    with_exclusions do |checkout, _base, _head, bin|
      base, head = start_empty_preview(checkout)
      drop_object(checkout, "#{base}:.agents/shaka/config.yml")
      fake_reviewers(bin, head)
      assert_refused(*review(checkout, base, head, bin, reviewer: 'claude'), 'git failed')
      assert_refused(*review(checkout, base, head, bin, reviewer: 'claude', settings_ref: base,
                                                        repository: 'shakacode/shaka'), 'Cannot read')
      assert_refused(*checkpoint(checkout, base, head, bin), 'git failed')
    end
  end

  def start_empty_preview(checkout)
    commands = File.join(checkout, '.agents/shaka/bin')
    FileUtils.mkdir_p(commands)
    %w[setup validate test].each { |name| write_executable(commands, name, "#!/bin/sh\n") }
    base = commit_all!(checkout, 'caller.rb' => "old_call\n")
    head = commit_all!(checkout, 'caller.rb' => "new_call\n")
    Shaka::Configuration::SettingsPreview.new(root: checkout).start(team_exclusions_commit(checkout, base, []))
    [base, head]
  end

  def drop_object(checkout, spec)
    oid = git!(checkout, 'rev-parse', spec).strip
    FileUtils.rm_f(File.join(checkout, '.git', 'objects', oid[0, 2], oid[2..]))
  end

  def codex_env(bin, home) = { 'REVIEW_TRACE' => "#{bin}/trace.json", 'CODEX_HOME' => home }

  # Break caught: the sign-in file leaves after the launch check, and Codex starts from the user's own home.
  def test_codex_is_not_launched_when_its_sign_in_file_leaves_after_the_check
    with_exclusions do |checkout, base, head, bin|
      fake_reviewers(bin, head)
      leave = "File.delete(#{File.join(bin, '.codex/auth.json').inspect}) if ARGV.first == 'sandbox'"
      codex = File.join(bin, 'codex')
      File.write(codex, File.read(codex).sub("require 'json'", "require 'json'\n#{leave}"))
      result, trace = review(checkout, base, head, bin)
      assert_nil trace, 'the reviewer was launched'
      assert_includes result['reason'], 'sign-in file left before the reviewer started'
    end
  end

  # Break caught: Codex is absent at the launch check, appears before the launch, and starts without the profile.
  def test_a_codex_absent_at_the_launch_check_is_never_launched
    Dir.mktmpdir do |bin|
      write_executable(bin, 'codex', "#!/bin/sh\ntouch #{bin}/launched\n")
      options = { reviewer: 'openai/codex', codex_executable: false, capture_usage: false }
      cli = Shaka::LocalReviewCli.new(options, root: bin, report: "#{bin}/report", candidate_root: Dir.pwd, path: bin)
      assert_equal 'executable_missing', cli.run('prompt')['failure_stage']
      refute_path_exists File.join(bin, 'launched')
    end
  end

  def test_installed_codex_opens_the_export_and_not_the_checkout
    codex = ENV.fetch('PATH').split(File::PATH_SEPARATOR).map { |entry| File.join(entry, 'codex') }
               .find { |path| File.executable?(path) }
    skip 'codex is not installed' unless codex
    [nil, '/tmp'].each do |parent|
      with_temporary_parent(parent) { assert_confined(codex) }
    end
  end

  private

  # A fake model launch behind the real sandbox command, so only the boundary check is real.
  def assert_confined(codex)
    with_exclusions(linked: true) do |checkout, base, head, bin|
      fake_reviewers(bin, head)
      File.rename(File.join(bin, 'codex'), File.join(bin, 'fake-codex'))
      write_executable(bin, 'codex', "#!/bin/sh\n[ \"$1\" = sandbox ] && exec '#{codex}' \"$@\"\n" \
                                     "exec '#{File.join(bin, 'fake-codex')}' \"$@\"\n")
      result, = review(checkout, base, head, bin)
      skip result['reason'] if result['reason']&.include?('sandbox check failed')
      assert_equal 'completed', result['status'], result['reason']
    end
  end

  def with_temporary_parent(parent)
    original = ENV.fetch('TMPDIR', nil)
    ENV['TMPDIR'] = parent if parent
    yield
  ensure
    ENV['TMPDIR'] = original
  end
end
