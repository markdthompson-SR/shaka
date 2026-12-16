# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'fileutils'
require 'stringio'
require 'tmpdir'
require 'shaka/finish/command'
require_relative 'cli_merge_fixture'
require_relative 'finish_test'
require_relative 'settings_preview_fixture'

# Swaps PATH, captures the command's output, and answers gh for the finish command tests.
module FinishCommandCapture
  NO_CHECKS = { 'check-runs' => { 'total_count' => 0, 'check_runs' => [] }, 'status' => { 'statuses' => [] } }.freeze

  def self.graphql_pull(pull)
    wrap = ->(value) { value.is_a?(Hash) && value.key?('nodes') ? value : { 'nodes' => Array(value) } }
    wrapped = pull.merge('labels' => wrap.call(pull['labels']),
                         'closingIssuesReferences' => wrap.call(pull['closingIssuesReferences']))
    { 'data' => { 'repository' => { 'pullRequest' => wrapped } } }
  end

  private

  def graphql_pull(pull) = FinishCommandCapture.graphql_pull(pull)

  # Answers each gh call the finish makes; `checks` holds the check-runs and status pages for the head.
  def finish_runner(pull, file: 'app.rb', checks: NO_CHECKS)
    lambda do |argv, stdin_data:|
      assert_kind_of String, stdin_data
      [JSON.generate(gh_answer(argv.values_at(1, 2).join(' '), pull, file, checks)), '', FinishTest::STATUS.new(0)]
    end
  end

  def gh_answer(call, pull, file, checks)
    case call
    when 'api graphql' then graphql_pull(pull)
    when /\Arepo / then { 'defaultBranchRef' => { 'name' => 'main' } }
    when %r{/check-runs} then checks['check-runs']
    when %r{/status} then { 'sha' => pull['headRefOid'], 'total_count' => 0 }.merge(checks['status'])
    when %r{/pulls/\d+/files} then [{ 'filename' => file, 'status' => 'modified' }]
    when %r{/git/matching-refs/shaka/qa-required/} then []
    else flunk("Unexpected command: #{call}")
    end
  end

  def with_path(path)
    original = ENV.fetch('PATH')
    ENV['PATH'] = path
    yield
  ensure
    ENV['PATH'] = original
  end

  def capture
    stdout = StringIO.new
    original = $stdout
    $stdout = stdout
    stderr = $stderr
    $stderr = @stderr = StringIO.new
    status = yield
    [stdout.string, status]
  ensure
    $stdout = original
    $stderr = stderr
  end
end

class FinishCommandGitSafetyTest < Minitest::Test
  def setup = WINDOWS ? skip('Windows does not select extensionless Git wrappers') : super

  def test_recorded_qa_does_not_run_a_git_wrapper_with_a_checkout_interpreter
    Dir.mktmpdir do |directory|
      root = File.join(directory, 'checkout')
      system(TEST_GIT, 'init', '-q', root, exception: true)
      install_git_wrapper(directory, root)
      output, error, status = run_finish(directory, root)
      assert_predicate status, :success?, error
      refute_path_exists File.join(directory, 'git-ran')
      assert_match(/git interpreter resolves inside candidate checkout/,
                   JSON.parse(output).fetch('requiredLabelsUnavailable'))
    end
  end

  private

  def install_git_wrapper(directory, root)
    interpreter = File.join(root, 'interpreter')
    File.write(interpreter, "#!/bin/sh\ntouch '#{directory}/git-ran'\nexit 1\n")
    File.chmod(0o755, interpreter)
    File.write(wrapper = File.join(directory, 'git'), "#!#{interpreter}\n")
    File.chmod(0o755, wrapper)
  end

  def run_finish(directory, root)
    File.write(gh = File.join(directory, 'gh'), gh_script)
    File.chmod(0o755, gh)
    path = [directory, ENV.fetch('PATH')].join(File::PATH_SEPARATOR)
    Open3.capture3({ 'PATH' => path }, *SHAKA_COMMAND, 'finish', 'acme/app', '7',
                   '--root', root, '--ref', FinishTest::BASE, chdir: root)
  end

  def gh_script
    <<~SH
      #!/bin/sh
      case "$1$2" in
        apigraphql) cat >/dev/null; echo '#{fork_pull_json}' ;;
        repo*) echo '{"defaultBranchRef":{"name":"main"}}' ;;
        *matching-refs*) echo '[{"ref":"refs/shaka/qa-required/7/decision","object":{"type":"commit","sha":"#{FinishTest::BASE}"}}]' ;;
        *files*) echo '[{"filename":"app.rb","status":"modified"}]' ;;
        *check-runs*) echo '{"total_count":0,"check_runs":[]}' ;;
        *status*) echo '{"sha":"#{FinishTest::HEAD}","total_count":0,"statuses":[]}' ;;
        */pulls/7) echo '{"number":7,"state":"open","head":{"sha":"#{FinishTest::HEAD}"},"base":{"ref":"main"}}' ;;
        *) exit 1 ;;
      esac
    SH
  end

  def fork_pull_json
    JSON.generate(FinishCommandCapture.graphql_pull(FinishTest::PULL.merge('isCrossRepository' => true)))
  end
end

# The finish command reads the live PR and its head's hosted checks through gh and prints the plan.
class FinishCommandTest < Minitest::Test
  include FinishCommandCapture

  STATUS = FinishTest::STATUS
  PULL = FinishTest::PULL
  HEAD = FinishTest::HEAD
  RUNS = { 'total_count' => 2, 'check_runs' => [
    { 'name' => 'validate', 'status' => 'completed', 'conclusion' => 'failure', 'head_sha' => HEAD,
      'details_url' => 'https://ci/1' },
    { 'name' => 'lint', 'status' => 'in_progress', 'conclusion' => nil, 'head_sha' => HEAD, 'details_url' => '' }
  ] }.freeze
  STATUSES = { 'sha' => HEAD, 'total_count' => 1,
               'statuses' => [{ 'context' => 'ci/legacy', 'state' => 'success', 'target_url' => '' }] }.freeze

  def test_a_gh_inside_the_checkout_never_runs
    skip 'The stand-in gh commands are POSIX shell scripts' if Gem.win_platform?
    Dir.mktmpdir do |directory|
      checkout, path = two_gh_commands(directory)

      output, status = with_path(path) { capture { Shaka::Finish::Command.run(['acme/app', '7', '--root', checkout]) } }

      assert_equal [0, HEAD], [status, JSON.parse(output).fetch('head')]
      refute_path_exists File.join(directory, 'candidate-ran')
    end
  end

  def test_hosted_checks_count_check_runs_and_commit_statuses_for_the_head
    output, status = capture { Shaka::Finish::Command.run(['https://github.com/acme/app/pull/7', '--review'], runner:) }

    checks = JSON.parse(output).fetch('hosted_checks')
    assert_equal 0, status
    assert_equal [HEAD, 3], checks.values_at('head', 'total')
    assert_equal [{ 'name' => 'lint', 'link' => '' }], checks.fetch('pending')
    assert_equal [['ci/legacy', 'pass', ''], ['lint', 'pending', ''], %w[validate fail https://ci/1]],
                 checks.fetch('states')
    assert_equal({ 'fail' => 1, 'pending' => 1, 'pass' => 1 }, checks.fetch('counts'))
    assert_equal [{ 'name' => 'validate', 'link' => 'https://ci/1' }], checks.fetch('failed')
  end

  # shaka/evidence passes only after a finish publishes, so it is neither a failure to fix nor a reread change.
  def test_hosted_checks_leave_out_the_shaka_evidence_status
    evidence = { 'context' => 'shaka/evidence', 'state' => 'failure', 'target_url' => 'https://run/1' }
    statuses = STATUSES.merge('total_count' => 2, 'statuses' => STATUSES['statuses'] + [evidence])
    output, = capture { Shaka::Finish::Command.run(['acme/app', '7'], runner: runner(statuses:)) }

    checks = JSON.parse(output).fetch('hosted_checks')
    assert_equal [3, { 'fail' => 1, 'pending' => 1, 'pass' => 1 }], checks.values_at('total', 'counts')
    assert_equal [{ 'name' => 'validate', 'link' => 'https://ci/1' }], checks.fetch('failed')
    refute(checks.fetch('states').any? { it.first == 'shaka/evidence' })
  end

  # `description` refuses a settings change, so a finish stops before an optional step publishes anything.
  def test_refuses_a_pr_that_changes_shaka_settings
    _output, status = capture { Shaka::Finish::Command.run(['acme/app', '7'], runner: runner('.agents/shaka/config.yml')) }

    assert_equal 1, status
  end

  # GH_HOST can point gh at an Enterprise host with the same owner, repository, and number.
  def test_refuses_a_pr_from_another_host
    enterprise = lambda do |_argv, **|
      [JSON.generate(graphql_pull(PULL.merge('url' => 'https://ghe.example/acme/app/pull/7'))), '', STATUS.new(0)]
    end

    _output, status = capture { Shaka::Finish::Command.run(['acme/app', '7'], runner: enterprise) }

    assert_equal 1, status
    assert_includes @stderr.string, 'https://ghe.example/acme/app/pull/7'
  end

  # The default branch matters only for pushing, so an unreadable one leaves a report-only plan.
  def test_an_unreadable_default_branch_makes_fixes_report_only
    base = runner
    failing = lambda do |argv, stdin_data:|
      argv[1] == 'repo' ? ['', 'HTTP 502', STATUS.new(1)] : base.call(argv, stdin_data:)
    end

    output, status = capture { Shaka::Finish::Command.run(['acme/app', '7'], runner: failing) }

    assert_equal [0, false], [status, JSON.parse(output).dig('fixes', 'push')]
  end

  def test_the_command_refuses_a_missing_pr_number
    _output, status = capture { Shaka::Finish::Command.run(['acme/app'], runner: ->(*) { flunk 'read GitHub' }) }

    assert_equal 1, status
  end

  private

  def runner(file = 'app.rb', statuses: STATUSES)
    finish_runner(PULL, file:, checks: { 'check-runs' => RUNS, 'status' => statuses })
  end

  # A checkout whose bin/gh comes first on PATH and would leave a sentinel, then a trusted gh that answers.
  def two_gh_commands(directory)
    checkout = File.join(directory, 'checkout')
    trusted = File.join(directory, 'trusted')
    FileUtils.mkdir_p([File.join(checkout, 'bin'), trusted])
    system('git', 'init', '-q', checkout, exception: true)
    script(File.join(checkout, 'bin', 'gh'), "touch #{File.join(directory, 'candidate-ran')}\nexit 1")
    script(File.join(trusted, 'gh'), trusted_gh)
    [checkout, [File.join(checkout, 'bin'), trusted, ENV.fetch('PATH')].join(File::PATH_SEPARATOR)]
  end

  def trusted_gh
    <<~SH
      case "$1$2" in
        apigraphql) cat >/dev/null; echo '#{JSON.generate(graphql_pull(PULL))}' ;;
        repo*) echo '{"defaultBranchRef":{"name":"main"}}' ;;
        *files*) echo '[{"filename":"app.rb","status":"modified"}]' ;;
        *matching-refs*) echo '[]' ;;
        *check-runs*) echo '{"total_count":0,"check_runs":[]}' ;;
        *) echo '{"sha":"#{HEAD}","total_count":0,"statuses":[]}' ;;
      esac
    SH
  end

  def script(file, body)
    File.write(file, "#!/bin/sh\n#{body}\n")
    File.chmod(0o755, file)
  end
end

module FinishCommandQaFixture
  STATUS = FinishTest::STATUS
  PULL = FinishTest::PULL
  HEAD = FinishTest::HEAD

  private

  def finish_plan(args, runner)
    output, status = capture { Shaka::Finish::Command.run(args, runner:) }
    assert_equal 0, status
    JSON.parse(output)
  end

  def finish_qa_runner(base, denied: false)
    lambda do |argv, stdin_data:|
      rows = case argv[2]
             when 'repos/acme/app/git/matching-refs/shaka/qa-required/7/decision'
               next ['', 'gh: cannot read the QA record (HTTP 403)', STATUS.new(1)] if denied

               [{ 'ref' => 'refs/shaka/qa-required/7/decision', 'object' => { 'type' => 'commit', 'sha' => HEAD } }]
             when 'repos/acme/app/pulls/7'
               { 'number' => 7, 'state' => 'open', 'head' => { 'sha' => HEAD }, 'base' => { 'ref' => 'main' } }
             end
      rows ? [JSON.generate(rows), '', STATUS.new(0)] : base.call(argv, stdin_data:)
    end
  end

  def finish_approval_runner(base, repush: false, revoke: false)
    first = activity(1, '12:01:00')
    activities = [first, repush ? activity(2, '12:03:00') : first]
    lambda do |argv, stdin_data:|
      path = argv[2]
      response = path.include?('/activity?') ? [activities.shift] : approval_response(path, revoke && activities.empty?)
      response ? [JSON.generate(response), '', STATUS.new(0)] : base.call(argv, stdin_data:)
    end
  end

  def approval_response(path, revoked)
    case path
    when 'repos/acme/app/pulls/7' then rest_approved_pull
    when %r{/events\?}
      [{ 'event' => 'labeled', 'created_at' => '2026-11-28T12:02:00Z',
         'actor' => { 'login' => 'qa' }, 'label' => { 'name' => 'qa-approved' } }]
    when %r{/collaborators/qa/permission}
      { 'permission' => revoked ? 'read' : 'write', 'user' => { 'login' => 'qa' } }
    end
  end

  def activity(id, time)
    { 'ref' => 'refs/heads/task', 'after' => HEAD, 'id' => id, 'timestamp' => "2026-11-28T#{time}Z" }
  end

  def rest_approved_pull
    head = { 'sha' => HEAD, 'ref' => 'task', 'repo' => { 'full_name' => 'acme/app' } }
    { 'number' => 7, 'state' => 'open', 'head' => head,
      'base' => { 'ref' => 'main' }, 'labels' => [{ 'name' => 'qa-approved' }] }
  end
end

class FinishCommandQaTest < Minitest::Test
  include FinishCommandCapture
  include CliMergeFixture

  include FinishCommandQaFixture

  def test_a_fork_finish_reads_a_record_without_changing_its_authority
    pull = PULL.merge('isCrossRepository' => true)
    ref = IO.popen(%w[git rev-parse HEAD], &:read).strip
    base = finish_runner(pull)
    output, status = capture do
      Shaka::Finish::Command.run(%W[acme/app 7 --ref #{ref}], runner: finish_qa_runner(base))
    end

    plan = JSON.parse(output)
    assert_equal [0, true, ['qa-approved'], 'never', false],
                 [status, *plan.values_at('qaRequired', 'requiredLabelsPending', 'merge'), plan.dig('fixes', 'push')]
  end

  def test_a_denied_qa_record_is_not_a_verified_absence
    denied = finish_qa_runner(finish_runner(PULL), denied: true)
    output, status = capture { Shaka::Finish::Command.run(%w[acme/app 7], runner: denied) }
    assert_equal 0, status
    plan = JSON.parse(output)
    refute plan.key?('qaRequired')
    assert_includes plan.fetch('requiredLabelsUnavailable'), 'Cannot read the QA decision record'
  end

  def test_a_same_sha_repush_during_a_finish_reread_keeps_qa_pending
    ref = IO.popen(%w[git rev-parse HEAD], &:read).strip
    runner = finish_approval_runner(finish_qa_runner(finish_runner(PULL)), repush: true)
    output, status = capture { Shaka::Finish::Command.run(%W[acme/app 7 --reread --ref #{ref}], runner:) }

    plan = JSON.parse(output)
    assert_equal [0, true, ['qa-approved'], 'never'],
                 [status, *plan.values_at('qaRequired', 'requiredLabelsPending', 'merge')]
  end

  def test_a_writer_revoked_during_a_finish_reread_cannot_clear_qa
    ref = IO.popen(%w[git rev-parse HEAD], &:read).strip
    runner = finish_approval_runner(finish_qa_runner(finish_runner(PULL)), revoke: true)
    output, status = capture { Shaka::Finish::Command.run(%W[acme/app 7 --reread --ref #{ref}], runner:) }

    plan = JSON.parse(output)
    assert_equal [0, true, ['qa-approved'], 'never'],
                 [status, *plan.values_at('qaRequired', 'requiredLabelsPending', 'merge')]
  end

  def test_a_fresh_qa_label_that_is_a_team_hold_cannot_approve_finish
    with_merge_repository(merge_policy.merge('hold_labels' => ['QA-Approved'])) do |root, ref|
      base = finish_runner(PULL)
      runner = finish_approval_runner(finish_qa_runner(base))
      args = %W[acme/app 7 --root #{root} --ref #{ref}]
      plan = finish_plan(args, runner)
      assert_equal [true, 'never'], plan.values_at('qaRequired', 'merge')
      assert_match(/hold label .* conflicts with the task/, plan.fetch('requiredLabelsUnavailable'))
      assert_equal [false, nil], finish_plan(args, base).values_at('qaRequired', 'requiredLabelsUnavailable')
    end
  end
end

class FinishCommandQaPreviewTest < Minitest::Test
  include SettingsPreviewFixture
  include FinishCommandCapture
  include FinishCommandQaFixture

  def test_a_selected_preview_hold_cannot_approve_finish
    with_preview_repository do |root, ref, _preview|
      policy = merge_policy.merge('hold_labels' => ['qa-approved'])
      source = write_settings(root, settings(root).merge('merge' => policy))
      select_preview(root, source, default_ref: ref)
      args = %W[acme/app 7 --root #{root} --ref #{ref}]
      runner = finish_approval_runner(finish_qa_runner(finish_runner(PULL)))

      plan = finish_plan(args, runner)
      assert_equal [true, 'never'], plan.values_at('qaRequired', 'merge')
      assert_match(/hold label .* conflicts with the task/, plan.fetch('requiredLabelsUnavailable'))
    end
  end
end
