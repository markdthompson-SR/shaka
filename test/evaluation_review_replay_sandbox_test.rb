# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../eval/lib/shaka/evaluation/review_replay_sandbox'

class EvaluationReviewReplaySandboxTest < Minitest::Test
  Sandbox = Shaka::Evaluation::ReviewReplaySandbox
  PROBE_SCRIPT = <<~SH
    #!/bin/sh
    for target; do :; done
    case "$target:$PROBE_RESULT" in
      */control:fail-control) printf 'stubbed sandbox startup error\n' >&2; exit 1 ;;
      */control:*|*/auth.json:read-login) printf 'replay-canary\n' ;;
      */prior-transcript.jsonl:missing-transcript) printf 'cat: %s: No such file or directory\n' "$target" >&2; exit 1 ;;
      *) printf 'cat: %s: Operation not permitted\n' "$target" >&2; exit 1 ;;
    esac
  SH

  def test_launcher_replaces_the_read_only_default_with_fixture_permissions
    Dir.mktmpdir do |fixture|
      arguments = Sandbox.exec_arguments(fixture, %w[exec -s read-only --ignore-user-config --json -])
      filesystem = %({":minimal"="read",#{File.realpath(fixture).to_json}="read"})

      assert_equal %w[-a never exec], arguments.first(3)
      assert_includes arguments, %(default_permissions="shaka-review-replay")
      assert_includes arguments, %(permissions.shaka-review-replay.network.enabled=false)
      assert_includes arguments, "permissions.shaka-review-replay.filesystem=#{filesystem}"
      assert_equal %w[--ignore-user-config --json -], arguments.last(3)
    end
  end

  def test_launcher_refuses_unrecognized_helper_shape
    assert_raises(ArgumentError) { Sandbox.exec_arguments(Dir.pwd, %w[exec -s workspace-write]) }
  end

  def test_preflight_requires_explicit_private_file_denials
    Dir.mktmpdir do |scratch|
      Sandbox.verify(fake_probe(scratch), { 'PROBE_RESULT' => 'deny' }, scratch)
    end
  end

  def test_preflight_reports_a_readable_login_canary
    error = failed_preflight('read-login')

    assert_includes error.message, 'dummy login file was readable'
    assert_includes error.message, 'eval/review-replay/README.md'
  end

  def test_preflight_reports_an_inconclusive_transcript_probe
    error = failed_preflight('missing-transcript')

    assert_includes error.message, 'dummy prior transcript did not receive an explicit permission denial'
  end

  def test_preflight_reports_an_unreadable_control_without_spilling_probe_output
    error = failed_preflight('fail-control')

    assert_includes error.message, 'fixture control file was not readable'
    refute_includes error.message, 'stubbed sandbox startup error'
  end

  private

  def failed_preflight(result)
    Dir.mktmpdir do |scratch|
      assert_raises(IOError) { Sandbox.verify(fake_probe(scratch), { 'PROBE_RESULT' => result }, scratch) }
    end
  end

  def fake_probe(scratch)
    path = File.join(scratch, 'codex')
    File.write(path, PROBE_SCRIPT, perm: 0o700)
    path
  end
end
