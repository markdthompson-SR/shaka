# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'doctor_helper'
require_relative 'repository_fixture'
require 'shaka/doctor/reviewer_probe'

# Uses fake reviewer executables; no account requests leave the machine.
module DoctorProbeFixture
  AGENT = { 'provider' => 'openai', 'model_family' => 'codex', 'model' => 'gpt-6-sol', 'effort' => 'medium' }.freeze
  # The stub reviewer exits at once, so this limit only matters when a busy machine delays its start.
  LAUNCH_TIMEOUT = 10

  private

  def with_candidate_git(root)
    original = ENV.fetch('PATH')
    directory = File.join(root, 'bin')
    FileUtils.mkdir_p(directory)
    marker = File.join(root, 'untrusted-git-ran')
    write_candidate_git(directory, marker)
    ENV['PATH'] = "#{directory}:#{original}"
    yield marker
    assert_equal "#{directory}:#{original}", ENV.fetch('PATH')
  ensure
    ENV['PATH'] = original
  end

  def write_candidate_git(directory, marker)
    File.write(File.join(directory, 'git'), "#!/bin/sh\ntouch '#{marker}'\nexit 1\n")
    File.chmod(0o700, File.join(directory, 'git'))
  end

  def nested_candidate_probe(root, path, trace)
    ref = commit_probe_configuration(root)
    nested = File.join(root, 'subdir')
    unsafe = File.join(root, 'bin')
    FileUtils.mkdir_p([nested, unsafe])
    marker = File.join(root, 'untrusted-codex-ran')
    write_codex(unsafe, marker, success: true)
    write_codex(path, trace, success: true)
    subject = Shaka::Doctor::ReviewerProbe.new(root: nested, path: "#{unsafe}:#{path}", timeout: LAUNCH_TIMEOUT, ref:)
    [subject, marker]
  end

  def change_candidate_model(root)
    config = seam('review' => review_policy('local_review_agents' => [AGENT.merge('model' => 'gpt-6-astra')]))
    File.write(File.join(root, '.agents/shaka/config.yml'), YAML.dump(config))
  end

  def with_probe
    with_repository('review' => review_policy('local_review_agents' => [AGENT])) do |root|
      Dir.mktmpdir('doctor-probe-cli') do |path|
        without_machine_reviewers { yield root, path, File.join(path, 'trace.json') }
      end
    end
  end

  # The reviewer list in the developer's own home adds fallbacks these tests do not expect.
  def without_machine_reviewers
    original = ENV.to_h
    Dir.mktmpdir('doctor-probe-home') do |home|
      ENV['HOME'] = home
      yield
    ensure
      ENV.replace(original)
    end
  end

  def commit_probe_configuration(root)
    commands = [%w[init -q], %w[config user.email fixture@example.com], %w[config user.name Fixture],
                %w[add .], %w[commit -qm fixture]]
    commands.each { |arguments| system(TEST_GIT, '-C', root, *arguments, exception: true) }
    Open3.capture2(TEST_GIT, '-C', root, 'rev-parse', 'HEAD').first.strip
  end

  def with_timeout_capture(deadlines)
    original = Shaka::LocalReviewProcess.method(:capture)
    Shaka::LocalReviewProcess.define_singleton_method(:capture, timeout_capture(deadlines))
    yield
  ensure
    Shaka::LocalReviewProcess.define_singleton_method(:capture, original) if original
  end

  def timeout_capture(deadlines)
    lambda do |_args, **options|
      deadlines << options.fetch(:timeout)
      ['', '', nil]
    end
  end

  def probe(root, path, agent: AGENT, timeout: LAUNCH_TIMEOUT)
    review = { 'local_review_agents' => [agent] }
    Shaka::Doctor::ReviewerProbe.new(root:, path:, timeout:).call(review)
  end

  def write_codex(path, trace, success:)
    File.write(File.join(path, 'codex'), codex_script(trace, success))
    File.chmod(0o700, File.join(path, 'codex'))
  end

  def codex_script(trace, success)
    <<~RUBY
      #!#{RbConfig.ruby}
      require 'json'
      trace = #{trace.inspect}
      count = File.exist?(trace) ? JSON.parse(File.read(trace)).fetch('count') + 1 : 1
      File.write(trace, JSON.generate(args: ARGV, cwd: Dir.pwd, count: count))
      STDIN.read
      if #{success}
        File.write(ARGV.fetch(ARGV.index('-o') + 1), 'OK')
      else
        puts JSON.generate(type: 'error', message: "The 'gpt-6-sol' model is not supported when using Codex with a ChatGPT account.")
        exit 1
      end
    RUBY
  end
end

# Exercises the command parser, settings lookup, and probe adapter together.
class DoctorStartupCommandTest < Minitest::Test
  include DoctorHelper
  include RepositoryConfigTestHelpers
  include DoctorProbeFixture

  def test_command_passes_selected_reviewers_to_the_adapter
    with_startup_command(enabled: true) do |arguments, trace|
      _out, error = capture_io { assert_equal 0, Shaka::Doctor.run(arguments) }
      assert_empty error
      assert_equal 1, JSON.parse(File.read(trace)).fetch('count')
    end
  end

  def test_command_probes_a_mixed_case_reviewer_value
    with_startup_command(enabled: true) do |arguments, trace|
      arguments[arguments.index('codex/gpt-6-sol')] = 'Codex/GPT-6-Sol'
      _out, error = capture_io { assert_equal 0, Shaka::Doctor.run(arguments) }
      assert_empty error
      assert_equal 1, JSON.parse(File.read(trace)).fetch('count')
    end
  end

  def test_command_passes_disabled_startup_to_the_adapter
    with_startup_command(enabled: false) do |arguments, trace|
      out, error = capture_io { assert_equal 0, Shaka::Doctor.run(arguments) }
      assert_empty error
      assert_includes out, 'Startup probe disabled'
      refute_path_exists trace
    end
  end

  def test_startup_does_not_run_unrelated_doctor_checks
    [true, false].each do |enabled|
      with_startup_command(enabled:) do |arguments, _trace|
        Shaka::Doctor::System.define_singleton_method(:default) { raise Shaka::Error, 'unrelated doctor failure' }
        out, error = capture_io { assert_equal 0, Shaka::Doctor.run(arguments) }
        assert_empty error
        assert_equal 'healthy', JSON.parse(out).fetch('status')
      end
    end
  end

  # A value must name a supported CLI, so an unsupported reviewer is refused before any probe.
  def test_unsupported_reviewer_has_a_nonzero_exit_status
    with_startup_command(enabled: true, reviewer: 'custom/reviewer') do |arguments, trace|
      out, error = capture_io { assert_equal 1, Shaka::Doctor.run(arguments) }
      assert_empty out
      assert_includes error, 'CLI[/MODEL]'
      refute_path_exists trace
    end
  end

  # No --reviewer value names an entry no CLI adapter runs, so the probe covers every configured entry:
  # that one is never launched, and the degraded startup probe exits nonzero.
  def test_unverified_probe_has_a_nonzero_exit_status
    with_probe do |root, path, trace|
      options = unsupported_probe_options(root)
      write_codex(path, trace, success: true)
      with_startup_system(path) do
        out, = capture_io { assert_equal 1, Shaka::Doctor::ReviewerProbe.run(root:, **options) }
        assert_equal 'degraded', JSON.parse(out).fetch('status')
      end
      refute_path_exists trace
    end
  end

  private

  def unsupported_probe_options(root)
    entry = { 'provider' => 'custom', 'model_family' => 'reviewer' }
    path = File.join(root, '.agents/shaka/config.yml')
    config = YAML.safe_load_file(path)
    config['review']['local_review_agents'] = [entry]
    File.write(path, YAML.dump(config))
    { ref: commit_probe_configuration(root), timeout: LAUNCH_TIMEOUT, startup: true,
      reviewers: nil }
  end

  def with_startup_command(enabled:, reviewer: 'codex/gpt-6-sol')
    with_probe do |root, path, trace|
      configure_startup_command(root, enabled)
      ref = commit_probe_configuration(root)
      write_codex(path, trace, success: true)
      args = ['--root', root, '--host', 'codex', '--startup-review', '--ref', ref, '--reviewer', reviewer]
      with_startup_system(path) { yield args, trace }
    end
  end

  def configure_startup_command(root, enabled)
    path = File.join(root, '.agents/shaka/config.yml')
    config = YAML.safe_load_file(path)
    config['review']['startup_check'] = enabled
    config['review']['local_review_agents'] << { 'provider' => 'xai', 'model_family' => 'grok' }
    File.write(path, YAML.dump(config))
  end

  def with_startup_system(path)
    original = ENV.fetch('PATH')
    original_system = Shaka::Doctor::System.method(:default)
    system = stub_system(DEFAULTS)
    ENV['PATH'] = "#{path}:#{original}"
    Shaka::Doctor::System.define_singleton_method(:default) { system }
    yield
  ensure
    ENV['PATH'] = original
    Shaka::Doctor::System.define_singleton_method(:default, original_system)
  end
end

class DoctorProbeTest < Minitest::Test
  include DoctorHelper
  include RepositoryConfigTestHelpers
  include DoctorProbeFixture

  def test_probe_preserves_settings_and_runs_once_outside_the_candidate
    with_probe do |root, path, trace|
      write_codex(path, trace, success: true)
      item = probe(root, path)
      invocation = JSON.parse(File.read(trace))

      assert_probe_invocation(item, invocation, root)
    end
  end

  def test_account_refusal_is_reported_without_retry_or_provider_outage_claim
    with_probe do |root, path, trace|
      write_codex(path, trace, success: false)
      item = probe(root, path)

      assert_equal 'failed', item.fetch(:status)
      assert_includes item.fetch(:summary), 'account_model_refused'
      assert_includes item.fetch(:summary), 'diagnostic'
      assert_includes item.fetch(:guidance), 'user'
      assert_equal 1, JSON.parse(File.read(trace)).fetch('count')
    end
  end

  def test_doctor_does_not_probe_without_explicit_opt_in
    with_probe do |root, path, trace|
      write_codex(path, trace, success: true)
      doctor(root:, environment: { 'PATH' => path })
      refute_path_exists trace
    end
  end

  def test_unsupported_adapter_is_unverified_without_a_launch
    with_probe do |root, path, trace|
      item = probe(root, path, agent: { 'provider' => 'custom', 'model_family' => 'reviewer' })
      assert_equal 'degraded', item.fetch(:status)
      assert_includes item.fetch(:summary), 'unsupported'
      refute_path_exists trace
    end
  end

  def test_malformed_claude_effort_stops_before_probe
    with_probe do |root, path, trace|
      item = probe(root, path, agent: { 'provider' => 'anthropic', 'model_family' => 'claude', 'effort' => 'turbo' })
      assert_equal 'failed', item.fetch(:status)
      assert_includes item.fetch(:summary), 'not one of'
      refute_path_exists trace
    end
  end

  def test_timeout_reports_failure_and_never_retries
    with_probe do |root, path, trace|
      write_codex(path, trace, success: true)
      deadlines = []
      item = with_timeout_capture(deadlines) { probe(root, path, timeout: 1) }
      assert_equal 'failed', item.fetch(:status)
      assert_includes item.fetch(:summary), 'timed out after 1s'
      assert_equal [1], deadlines
      refute_path_exists trace
    end
  end

  def test_probe_reaches_the_doctor_report_once
    with_probe do |root, path, trace|
      write_codex(path, trace, success: true)
      settings = { timeout: LAUNCH_TIMEOUT, ref: commit_probe_configuration(root) }
      subject = Shaka::Doctor.new(root:, environment: { 'PATH' => path },
                                  system: stub_system(DEFAULTS), probe: settings)
      assert_includes subject.report, '[HEALTHY] Reviewer availability'
      refute_includes subject.report, 'no reviewer was launched'
      subject.blocked?
      assert_equal 1, JSON.parse(File.read(trace)).fetch('count')
    end
  end

  private

  def assert_probe_invocation(item, invocation, root)
    assert_equal 'healthy', item.fetch(:status)
    assert_includes invocation.fetch('args'), 'gpt-6-sol'
    assert_includes invocation.fetch('args'), 'model_reasoning_effort="medium"'
    assert_includes invocation.fetch('args'), '--ignore-user-config'
    refute invocation.fetch('cwd').start_with?(root)
    assert_equal 1, invocation.fetch('count')
    refute_path_exists invocation.fetch('cwd')
    assert_includes item.fetch(:summary), 'not a completed review'
  end
end

# Covers configuration reads before any potentially billable launch.
class DoctorProbeTrustTest < Minitest::Test
  include DoctorHelper
  include RepositoryConfigTestHelpers
  include DoctorProbeFixture

  def test_candidate_settings_cannot_choose_billable_probe_settings
    with_probe do |root, path, trace|
      ref = commit_probe_configuration(root)
      change_candidate_model(root)
      write_codex(path, trace, success: true)
      item = Shaka::Doctor::ReviewerProbe.new(root:, path:, timeout: LAUNCH_TIMEOUT, ref:).for_repository
      assert_equal 'healthy', item.fetch(:status)
      assert_includes JSON.parse(File.read(trace)).fetch('args'), 'gpt-6-sol'
    end
  end

  def test_missing_ref_does_not_launch_a_billable_probe
    with_probe do |root, path, trace|
      write_codex(path, trace, success: true)
      item = Shaka::Doctor::ReviewerProbe.new(root:, path:, timeout: LAUNCH_TIMEOUT).for_repository
      assert_equal 'failed', item.fetch(:status)
      refute_path_exists trace
    end
  end

  def test_nested_root_cannot_launch_an_executable_elsewhere_in_the_checkout
    with_probe do |root, path, trace|
      subject, marker = nested_candidate_probe(root, path, trace)
      item = subject.for_repository
      assert_equal 'healthy', item.fetch(:status)
      refute_path_exists marker
      assert_path_exists trace
    end
  end

  def test_candidate_git_is_not_used_to_read_trusted_probe_settings
    with_probe do |root, path, trace|
      ref = commit_probe_configuration(root)
      write_codex(path, trace, success: true)
      with_candidate_git(root) do |marker|
        item = Shaka::Doctor::ReviewerProbe.new(root:, path:, timeout: LAUNCH_TIMEOUT, ref:).for_repository
        assert_equal 'healthy', item.fetch(:status)
        refute_path_exists marker
        assert_includes JSON.parse(File.read(trace)).fetch('args'), 'gpt-6-sol'
      end
    end
  end
end

# Startup selection keeps unused fallbacks out of billable checks.
class DoctorStartupProbeTest < Minitest::Test
  include DoctorHelper
  include RepositoryConfigTestHelpers
  include DoctorProbeFixture

  def test_selected_probe_leaves_unused_fallbacks_unlaunched
    with_probe do |root, path, trace|
      write_codex(path, trace, success: true)
      review = { 'local_review_agents' => [AGENT, { 'provider' => 'xai', 'model_family' => 'grok' }] }
      subject = Shaka::Doctor::ReviewerProbe.new(root:, path:, timeout: LAUNCH_TIMEOUT,
                                                 reviewers: [Shaka::ReviewAttestation.parse('codex/gpt-6-sol')])
      item = subject.call(review)

      assert_equal 'healthy', item.fetch(:status)
      assert_equal 1, JSON.parse(File.read(trace)).fetch('count')
      refute_includes item.fetch(:summary), 'grok'
    end
  end

  def test_unconfigured_selection_fails_before_any_launch
    with_probe do |root, path, trace|
      write_codex(path, trace, success: true)
      reviewers = %w[codex/gpt-6-sol claude].map { Shaka::ReviewAttestation.parse(it) }
      subject = Shaka::Doctor::ReviewerProbe.new(root:, path:, timeout: LAUNCH_TIMEOUT, reviewers:)
      error = assert_raises(Shaka::Error) { subject.call('local_review_agents' => [AGENT]) }

      assert_includes error.message, 'claude'
      refute_path_exists trace
    end
  end

  def test_startup_switch_skips_launch
    with_probe do |root, path, trace|
      write_codex(path, trace, success: true)
      review = { 'startup_check' => false, 'local_review_agents' => [AGENT] }
      options = { root:, path:, timeout: LAUNCH_TIMEOUT, reviewers: [Shaka::ReviewAttestation.parse('codex/gpt-6-sol')] }
      item = Shaka::Doctor::ReviewerProbe.new(**options, startup: true).call(review)

      assert_equal 'healthy', item.fetch(:status)
      assert_includes item.fetch(:summary), 'disabled'
      refute_path_exists trace
    end
  end

  def test_explicit_diagnostic_ignores_startup_opt_out
    with_probe do |root, path, trace|
      write_codex(path, trace, success: true)
      review = { 'startup_check' => false, 'local_review_agents' => [AGENT] }
      item = Shaka::Doctor::ReviewerProbe.new(root:, path:, timeout: LAUNCH_TIMEOUT).call(review)
      assert_equal 'healthy', item.fetch(:status)
      assert_equal 1, JSON.parse(File.read(trace)).fetch('count')
    end
  end

  def test_startup_probe_uses_trusted_default_instead_of_candidate_opt_out
    with_probe do |root, path, trace|
      ref = commit_probe_configuration(root)
      disable_candidate_probe(root)
      write_codex(path, trace, success: false)
      reviewers = [Shaka::ReviewAttestation.parse('codex/gpt-6-sol')]
      subject = Shaka::Doctor::ReviewerProbe.new(root:, path:, timeout: LAUNCH_TIMEOUT, ref:, reviewers:, startup: true)
      item = subject.for_repository

      assert_equal 'failed', item.fetch(:status)
      assert_equal 1, JSON.parse(File.read(trace)).fetch('count')
    end
  end

  private

  def disable_candidate_probe(root)
    candidate = File.join(root, '.agents/shaka/config.yml')
    config = YAML.safe_load_file(candidate)
    config.fetch('review')['startup_check'] = false
    File.write(candidate, YAML.dump(config))
  end
end

class DoctorGeminiProbeTest < Minitest::Test
  include DoctorHelper
  include RepositoryConfigTestHelpers
  include DoctorProbeFixture

  GEMINI = { 'provider' => 'google', 'model_family' => 'gemini', 'model' => 'gemini-4-neon', 'effort' => 'low' }.freeze

  def test_gemini_probe_launches_isolated_agy
    with_probe do |root, path, trace|
      write_agy(path, trace, success: true)
      item = probe(root, path, agent: GEMINI)
      assert_gemini_probe(item, JSON.parse(File.read(trace)), root)
    end
  end

  def test_gemini_probe_rejects_invalid_effort_before_launch
    with_probe do |root, path, trace|
      write_agy(path, trace, success: true)
      item = probe(root, path, agent: GEMINI.merge('effort' => 'turbo'))
      assert_equal 'failed', item.fetch(:status)
      assert_includes item.fetch(:summary), 'not one of'
      refute_path_exists trace
    end
  end

  private

  def assert_gemini_probe(item, invocation, root)
    assert_equal 'healthy', item.fetch(:status)
    %w[--sandbox --disable-slash-commands gemini-4-neon].each { |arg| assert_includes invocation.fetch('args'), arg }
    refute invocation.fetch('cwd').start_with?(root)
  end

  def write_agy(path, trace, success:)
    File.write(File.join(path, 'agy'), agy_probe_script(trace, success))
    File.chmod(0o700, File.join(path, 'agy'))
  end

  def agy_probe_script(trace, success)
    <<~RUBY
      #!#{RbConfig.ruby}
      require 'json'
      File.write(#{trace.inspect}, JSON.generate(args: ARGV, cwd: Dir.pwd))
      STDIN.read
      puts JSON.generate(conversation_id: '11111111-1111-4111-8111-111111111111',
                         status: #{success ? "'SUCCESS'" : "'ERROR'"}, response: #{success ? "'OK'" : "''"})
      exit #{success ? 0 : 1}
    RUBY
  end
end

class DoctorOpencodeProbeTest < Minitest::Test
  include DoctorHelper
  include RepositoryConfigTestHelpers
  include DoctorProbeFixture

  OPENCODE = { 'provider' => 'anthropic', 'model_family' => 'opencode', 'model' => 'anthropic/claude-opus-5-5',
               'effort' => 'high' }.freeze

  def test_opencode_probe_launches_the_model_with_its_effort_outside_the_candidate
    with_probe do |root, path, trace|
      write_opencode(path, trace)
      item = probe(root, path, agent: OPENCODE)
      invocation = JSON.parse(File.read(trace))

      assert_equal 'healthy', item.fetch(:status), item[:summary]
      assert_equal 'anthropic/claude-opus-5-5#high', invocation.fetch('args').last
      refute invocation.fetch('cwd').start_with?(root)
    end
  end

  private

  def write_opencode(path, trace)
    File.write(File.join(path, 'opencode'), <<~SCRIPT)
      #!#{RbConfig.ruby}
      require 'json'
      STDIN.read
      File.write(#{trace.inspect}, JSON.generate(args: ARGV, cwd: Dir.pwd))
      puts JSON.generate(type: 'text', sessionID: 'ses_probe', part: { messageID: 'msg-1', text: 'OK' })
    SCRIPT
    File.chmod(0o700, File.join(path, 'opencode'))
  end
end
