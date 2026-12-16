# frozen_string_literal: true

require_relative 'test_helper'
require 'fileutils'
require 'json'
require 'shellwords'
require 'yaml'

# rubocop:disable-next Metrics/ClassLength
class ValidateWorkflowTest < Minitest::Test
  def setup
    @workflow = YAML.load_file(File.expand_path('../.github/workflows/validate.yml', __dir__))
    @steps = @workflow.dig('jobs', 'changes', 'steps')
    @detector_script = @steps.find { |step| step['id'] == 'changes' }.fetch('run')
  end

  def test_runs_required_validation_for_pull_requests_merge_groups_and_main
    on = @workflow['on'] || @workflow[true]

    assert_includes on.keys, 'pull_request'
    assert_includes on.keys, 'merge_group'
    assert_equal ['main'], on.dig('push', 'branches')
  end

  def test_cancels_only_obsolete_pull_request_validation
    concurrency = @workflow.fetch('concurrency')
    expected_group = '${{ github.workflow }}-${{ github.event.pull_request.number || github.run_id }}'

    assert_equal expected_group, concurrency.fetch('group')
    assert_equal "${{ github.event_name == 'pull_request' }}", concurrency.fetch('cancel-in-progress')
  end

  def test_checkout_has_the_history_needed_for_comparison
    %w[changes test rubocop].each do |job|
      checkout = step_using('actions/checkout@', @workflow.dig('jobs', job, 'steps'))

      assert_equal 0, checkout.dig('with', 'fetch-depth'), "expected fetch-depth: 0 in #{job}"
    end
  end

  def test_detector_and_validation_select_the_base_for_each_event_type
    %w[changes test rubocop].each do |job|
      base = effective_environment(job)['SHAKA_BASE_REF']
      assert_includes base, "github.event_name == 'pull_request' && github.event.pull_request.base.sha"
      assert_includes base, "github.event_name == 'merge_group' && github.event.merge_group.base_sha"
      assert_includes base, 'github.event.before'
    end
  end

  def test_detector_uses_the_shared_classifier
    assert_includes @detector_script, 'git diff --check'
    assert_includes @detector_script, 'git show "${SHAKA_BASE_REF}:bin/docs-only-change"'
    assert_includes @detector_script, '$RUNNER_TEMP/docs-only-change'
    refute_includes @detector_script, 'if bin/docs-only-change'
  end

  def test_docs_check_has_its_bundled_parsers_before_it_runs
    setup = step_using('ruby/setup-ruby@')
    assert_equal "steps.changes.outputs.docs_only == 'true'", setup['if']
    assert setup.dig('with', 'bundler-cache')
    docs = @steps.find { |step| step['name'] == 'Report documentation-only validation' }
    assert_operator @steps.index(setup), :<, @steps.index(docs)
  end

  def test_full_validation_is_skipped_for_docs
    %w[test rubocop].each do |job|
      assert_equal "needs.changes.outputs.docs_only != 'true'", @workflow.dig('jobs', job, 'if')
    end
    assert_includes @workflow.dig('jobs', 'cache-durations', 'if'), "needs.changes.outputs.docs_only != 'true'"
  end

  def test_local_validation_checks_untracked_document_whitespace
    root = validation_fixture
    File.write(File.join(root, 'docs/00-empty.md'), '')
    File.write(File.join(root, 'docs/99-bad.md'), "bad  \n")
    output, status = run_local_validation(root)
    refute_predicate status, :success?
    assert_includes output, 'trailing whitespace'
  ensure
    FileUtils.remove_entry(root) if root && File.exist?(root)
  end

  def test_timed_untracked_whitespace_preserves_failure_with_closed_stderr
    Dir.mktmpdir('validate-docs-phases') do |directory|
      root = validation_fixture(File.join(directory, 'checkout'))
      File.write(File.join(root, 'docs/bad.md'), "bad  \n")
      assert_timed_whitespace_failure(root, File.join(directory, 'phases.jsonl'))
    end
  end

  def test_standalone_docs_validation_does_not_add_timing_records
    Dir.mktmpdir('validate-docs-phases') do |directory|
      root = validation_fixture(File.join(directory, 'checkout'))
      File.write(File.join(root, 'docs/guide.md'), "# Revised guide\n")
      log = File.join(directory, 'phases.jsonl')
      assert_predicate run_local_validation(root, { 'SHAKA_PHASE_LOG' => log }).last, :success?
      refute_path_exists log
    end
  end

  def test_external_hard_link_cannot_change_a_tracked_file
    skip 'Hard-link probe requires a POSIX filesystem' if Gem.win_platform?

    Dir.mktmpdir('validate-docs-phases') do |directory|
      root = validation_fixture(File.join(directory, 'checkout'))
      guide = File.join(root, 'docs/guide.md')
      log = File.join(directory, 'phases.jsonl')
      File.link(File.join(root, 'README.md'), log)
      File.write(guide, "# Revised guide\n")
      assert_predicate run_local_validation(root, { 'SHAKA_MANAGED_PHASE_LOG' => log }).last, :success?
      assert_equal "[Guide](docs/guide.md)\n", File.read(log)
    end
  end

  def test_documentation_fast_path_rejects_a_page_missing_from_navigation
    root = validation_fixture
    File.write(File.join(root, 'docs/new.md'), "# New guide\n")
    output, status = run_local_validation(root)

    refute_predicate status, :success?
    assert_includes output, 'Missing from docs/sidebars.json: new'
  ensure
    FileUtils.remove_entry(root) if root && File.exist?(root)
  end

  def test_documentation_fast_path_rejects_an_unresolved_anchor
    root = validation_fixture
    File.write(File.join(root, 'docs/guide.md'), "# Guide\nSee [setup](#set-up).\n")
    output, status = run_local_validation(root)

    refute_predicate status, :success?
    assert_includes output, 'docs/guide.md -> #set-up (missing anchor)'
  ensure
    FileUtils.remove_entry(root) if root && File.exist?(root)
  end

  def test_documentation_fast_path_rejects_an_agent_prompt_link
    root = validation_fixture
    target = 'https://github.com:443/shakacode/shaka/blob/main/skills/shaka/config/work-prompt.md'
    File.write(File.join(root, 'docs/guide.md'), "[Agent](#{target})\n")
    output, status = run_local_validation(root)
    refute_predicate status, :success?
    assert_includes output, 'Link a human guide, not agent instructions:'
  ensure
    FileUtils.remove_entry(root) if root && File.exist?(root)
  end

  def test_documentation_fast_path_runs_the_tests_that_name_a_changed_page
    root = validation_fixture
    File.write(File.join(root, 'docs/guide.md'), "# Clearer guide\n")

    output, status = run_local_validation(root)

    assert_predicate status, :success?, output
    assert_includes output, "RUN_TESTS --changed HEAD with #{File.realpath(root)}/Gemfile"
  ensure
    FileUtils.remove_entry(root) if root && File.exist?(root)
  end

  def test_documentation_fast_path_fails_when_those_tests_fail
    root = validation_fixture
    File.write(File.join(root, 'docs/guide.md'), "# Clearer guide\n")

    output, status = run_local_validation(root, { 'RUN_TESTS_STATUS' => '1' })

    refute_predicate status, :success?
    assert_includes output, 'RUN_TESTS --changed HEAD'
  ensure
    FileUtils.remove_entry(root) if root && File.exist?(root)
  end

  def test_remote_documentation_step_runs_the_tests_that_name_a_changed_page
    root = validation_fixture
    File.write(File.join(root, 'docs/guide.md'), "# Clearer guide\n")

    output, status = run_documentation_step(root)
    assert_predicate status, :success?, output
    assert_includes output, 'RUN_TESTS --changed HEAD'

    output, status = run_documentation_step(root, { 'RUN_TESTS_STATUS' => '1' })
    refute_predicate status, :success?
    refute_includes output, 'RuboCop skipped'
  ensure
    FileUtils.remove_entry(root) if root && File.exist?(root)
  end

  def test_local_validation_rejects_staged_whitespace_hidden_by_the_working_tree
    root = validation_fixture
    guide = File.join(root, 'docs/guide.md')
    File.write(guide, "bad  \n")
    git(root, 'add', 'docs/guide.md')
    File.write(guide, "# Guide\n")

    output, status = run_local_validation(root)

    refute_predicate status, :success?
    assert_includes output, 'trailing whitespace'
  ensure
    FileUtils.remove_entry(root) if root && File.exist?(root)
  end

  def test_local_validation_rejects_committed_whitespace_hidden_by_the_index
    root = validation_fixture
    hide_committed_guide_with_index(root, content: "bad  \n")

    output, status = run_local_validation(root, { 'SHAKA_BASE_REF' => 'HEAD^' })

    refute_predicate status, :success?
    assert_includes output, 'trailing whitespace'
  ensure
    FileUtils.remove_entry(root) if root && File.exist?(root)
  end

  def test_local_validation_rejects_committed_executable_doc_hidden_by_the_index
    root = validation_fixture
    hide_committed_guide_with_index(root, executable: true)

    output, status = run_local_validation(root, { 'SHAKA_BASE_REF' => 'HEAD^' })

    assert_predicate status, :success?, output
    assert_includes output, 'FULL_VALIDATION'
  ensure
    FileUtils.remove_entry(root) if root && File.exist?(root)
  end

  def test_local_validation_fails_when_untracked_inventory_fails
    root = validation_fixture
    File.write(File.join(root, 'docs/new.md'), "New\n")
    fake_git = install_failing_git(root, 'ls-files --others', 2, 'inventory failed', occurrence: 2)
    output, status = run_local_validation(root, { 'PATH' => "#{fake_git}:#{ENV.fetch('PATH')}" })
    assert_fake_git_ran(root)
    refute_predicate status, :success?
    assert_includes output, 'inventory failed'
  ensure
    FileUtils.remove_entry(root) if root && File.exist?(root)
  end

  def test_local_validation_fails_when_untracked_whitespace_check_errors
    root = validation_fixture
    File.write(File.join(root, 'docs/new.md'), "New\n")
    fake_git = install_failing_git(root, 'diff --no-index', 1, 'Could not access untracked document')
    output, status = run_local_validation(root, { 'PATH' => "#{fake_git}:#{ENV.fetch('PATH')}" })

    assert_fake_git_ran(root)
    refute_predicate status, :success?
    assert_includes output, 'Could not access untracked document'
  ensure
    FileUtils.remove_entry(root) if root && File.exist?(root)
  end

  def test_detector_falls_back_to_full_validation_for_an_unknown_base
    root = validation_fixture

    output, status, decision = run_detector(root, 'missing-base')

    assert_predicate status, :success?, output
    assert_equal "docs_only=false\n", decision
  ensure
    FileUtils.remove_entry(root) if root && File.exist?(root)
  end

  def test_documentation_change_selects_lightweight_remote_validation
    root = validation_fixture
    File.write(File.join(root, 'docs/guide.md'), "# Clearer guide\n")

    output, status, decision = run_detector(root, 'HEAD')

    assert_predicate status, :success?, output
    assert_equal "docs_only=true\n", decision
  ensure
    FileUtils.remove_entry(root) if root && File.exist?(root)
  end

  def test_detector_ignores_a_candidate_classifier_that_allows_code
    root = validation_fixture
    base = git(root, 'rev-parse', 'HEAD').strip
    File.write(File.join(root, 'bin/docs-only-change'), "#!/bin/sh\nexit 0\n")
    File.write(File.join(root, 'lib/example.rb'), "changed\n")

    output, status, decision = run_detector(root, base)

    assert_predicate status, :success?, output
    assert_equal "docs_only=false\n", decision
  ensure
    FileUtils.remove_entry(root) if root && File.exist?(root)
  end

  def test_detector_falls_back_when_the_base_has_no_classifier
    root = validation_fixture
    git(root, 'rm', 'bin/docs-only-change')
    git(root, 'commit', '-qm', 'Remove classifier')
    base = git(root, 'rev-parse', 'HEAD').strip
    File.write(File.join(root, 'docs/guide.md'), "# Clearer guide\n")

    output, status, decision = run_detector(root, base)

    assert_predicate status, :success?, output
    assert_equal "docs_only=false\n", decision
  ensure
    FileUtils.remove_entry(root) if root && File.exist?(root)
  end

  def test_mixed_whitespace_change_runs_full_local_validation
    root = validation_fixture
    caller = validation_fixture
    File.write(File.join(root, 'lib/example.rb'), "bad  \n")
    File.write(File.join(root, 'bin/docs-only-change'), "#!/bin/sh\nexit 0\n")
    File.write(File.join(caller, 'docs/guide.md'), "Caller docs\n")

    output, _status = run_local_validation(root, {}, chdir: caller)

    assert_includes output, 'FULL_VALIDATION'
  ensure
    FileUtils.remove_entry(root) if root && File.exist?(root)
    FileUtils.remove_entry(caller) if caller && File.exist?(caller)
  end

  def test_mixed_whitespace_change_selects_full_remote_validation
    root = validation_fixture
    File.write(File.join(root, 'lib/example.rb'), "bad  \n")

    output, status, decision = run_detector(root, 'HEAD')

    assert_predicate status, :success?, output
    assert_equal "docs_only=false\n", decision
  ensure
    FileUtils.remove_entry(root) if root && File.exist?(root)
  end

  private

  def assert_timed_whitespace_failure(root, log)
    plain, plain_status = run_local_validation(root, { 'SHAKA_PHASE_LOG' => nil }, close_stderr: true)
    File.write(log, '')
    timed, timed_status = run_local_validation(root, { 'SHAKA_MANAGED_PHASE_LOG' => log }, close_stderr: true)
    refute_predicate plain_status, :success?
    assert_equal [plain, plain_status.exitstatus], [timed, timed_status.exitstatus]
    phases = File.readlines(log).map { |entry| JSON.parse(entry).fetch('phase') }
    assert_equal %w[whitespace whitespace], phases
  end

  def effective_environment(job)
    @workflow.fetch('env', {}).merge(@workflow.dig('jobs', job, 'env') || {})
  end

  def step_using(action, steps = @steps)
    steps.find { |step| step['uses']&.start_with?(action) }
  end

  def git(root, *)
    output, status = Open3.capture2e('git', *, chdir: root)
    raise output unless status.success?

    output
  end

  def validation_fixture(root = Dir.mktmpdir('validate-docs'))
    FileUtils.mkdir_p([File.join(root, '.agents/shaka/bin'), File.join(root, 'bin'), File.join(root, 'docs'),
                       File.join(root, 'lib')])
    install_validation_scripts(root)
    File.write(File.join(root, 'README.md'), "[Guide](docs/guide.md)\n")
    File.write(File.join(root, 'docs/guide.md'), "# Guide\n")
    initialize_repository(root)
    install_bundle_stub(root)
    root
  end

  # Runs bundle exec without Bundler: on CI, a fixture outside the checkout has no installed gem path.
  def install_bundle_stub(root)
    directory = File.join(root, '.git/bundle-bin')
    FileUtils.mkdir_p(directory)
    File.write(File.join(directory, 'bundle'), %(#!/bin/sh\n[ "$1" = exec ] || exit 64\nshift\nexec "$@"\n))
    FileUtils.chmod(0o755, File.join(directory, 'bundle'))
  end

  def hide_committed_guide_with_index(root, content: "# Guide\n", executable: false)
    guide = File.join(root, 'docs/guide.md')
    File.write(guide, content)
    FileUtils.chmod(0o755, guide) if executable
    git(root, 'add', 'docs/guide.md')
    git(root, 'commit', '-qm', 'Commit defective documentation')
    File.write(guide, "# Guide\n")
    FileUtils.chmod(0o644, guide)
    git(root, 'add', 'docs/guide.md')
  end

  def install_validation_scripts(root)
    copy_validation_sources(root)
    File.write(File.join(root, 'docs/sidebars.json'), '{"docsSidebar":["guide"]}')
    File.write(File.join(root, 'bin/validate'), "#!/bin/sh\necho FULL_VALIDATION\n")
    File.write(File.join(root, 'bin/run-tests'), <<~'RUBY')
      puts "RUN_TESTS #{ARGV.join(' ')} with #{ENV.fetch('BUNDLE_GEMFILE', '')}"
      exit Integer(ENV.fetch('RUN_TESTS_STATUS', '0'))
    RUBY
    FileUtils.chmod(0o755, File.join(root, 'bin/validate'))
  end

  def copy_validation_sources(root)
    %w[Gemfile Gemfile.lock bin/docs-only-change bin/check-docs-navigation .agents/shaka/bin/validate].each do |path|
      FileUtils.mkdir_p(File.dirname(File.join(root, path)))
      FileUtils.cp(File.expand_path("../#{path}", __dir__), File.join(root, path))
    end
    FileUtils.cp_r(File.expand_path('../lib/shaka_docs', __dir__), File.join(root, 'lib/shaka_docs'))
  end

  def initialize_repository(root)
    git(root, 'init', '-q')
    git(root, 'config', 'user.email', 'test@example.com')
    git(root, 'config', 'user.name', 'Test User')
    git(root, 'add', '.')
    git(root, 'commit', '-qm', 'Initial')
  end

  def assert_fake_git_ran(root)
    assert_path_exists File.join(root, '.git/fake-git-counter'), 'The fake git never ran; check PATH inside the script.'
  end

  # rubocop:disable-next Metrics/MethodLength
  def install_failing_git(root, command, status, message, occurrence: 1)
    directory = File.join(root, '.git/fake-bin')
    FileUtils.mkdir_p(directory)
    counter = File.join(root, '.git/fake-git-counter')
    script = <<~SH
      #!/bin/sh
      case "$*" in
        *"#{command}"*)
          count=0
          [ ! -f #{Shellwords.escape(counter)} ] || read count < #{Shellwords.escape(counter)}
          count=$((count + 1))
          printf '%s\\n' "$count" > #{Shellwords.escape(counter)}
          [ "$count" -ne #{occurrence} ] || { printf '%s\\n' '#{message}' >&2; exit #{status}; }
          ;;
      esac
      exec #{Shellwords.escape(TEST_GIT)} "$@"
    SH
    File.write(File.join(directory, 'git'), script)
    FileUtils.chmod(0o755, File.join(directory, 'git'))
    directory
  end

  # A developer's BASH_ENV can put the real git ahead of a fake one on PATH.
  def run_local_validation(root, environment = {}, chdir: root, close_stderr: false)
    command = [fixture_environment(root, environment), File.join(root, '.agents/shaka/bin/validate')]
    return Open3.capture2(*command, chdir:, err: :close) if close_stderr

    Open3.capture2e(*command, chdir:)
  end

  def run_documentation_step(root, environment = {})
    script = @steps.find { |step| step['name'] == 'Report documentation-only validation' }.fetch('run')
    Open3.capture2e(fixture_environment(root, environment), 'bash', '-e', '-c', script, chdir: root)
  end

  def fixture_environment(root, environment)
    path = "#{File.join(root, '.git/bundle-bin')}:#{environment.fetch('PATH', ENV.fetch('PATH'))}"
    { 'BASH_ENV' => nil, 'SHAKA_BASE_REF' => 'HEAD' }.merge(environment, 'PATH' => path)
  end

  def run_detector(root, base)
    decision = File.join(root, 'decision')
    runner_temp = Dir.mktmpdir('validate-runner')
    script = File.join(runner_temp, 'detect-docs')
    File.write(script, @detector_script)
    env = { 'SHAKA_BASE_REF' => base, 'GITHUB_OUTPUT' => decision, 'RUNNER_TEMP' => runner_temp }
    output, status = Open3.capture2e(env, 'bash', '-euo', 'pipefail', script, chdir: root)
    [output, status, File.read(decision)]
  ensure
    FileUtils.remove_entry(runner_temp) if runner_temp && File.exist?(runner_temp)
  end
end
