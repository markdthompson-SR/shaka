# frozen_string_literal: true

require_relative 'evidence_fixture'

# A validate-local run counts as repository validation only without arguments and only when the trusted ref has it.
class EvidenceValidateLocalTest < Minitest::Test
  include EvidenceFixture

  def test_validate_local_without_arguments_satisfies_repository_validation
    with_checkout do |root, _ref|
      ref = add_validate_local(root)
      validation = run_check(root, ref, command: 'validate_local')
      with_results(validation:, review: review_check(root, ref)) do |paths|
        assert_equal 'ready', verify(root, ref, **paths).fetch('status')
      end
    end
  end

  def test_validate_local_receives_the_managed_phase_log
    with_checkout do |root, _ref|
      ref = add_validate_local(root, <<~'SH')
        #!/bin/sh
        test -n "$SHAKA_MANAGED_PHASE_LOG" && test "$SHAKA_MANAGED_PHASE_LOG" = "$SHAKA_PHASE_LOG" || exit 1
        printf '%s\n' '{"phase":"tests","duration_ms":7}' >> "$SHAKA_MANAGED_PHASE_LOG"
      SH

      validation = run_check(root, ref, command: 'validate_local')
      assert_equal({ 'tests' => 7 }, validation.fetch('phases'))
    end
  end

  def test_phase_log_uses_a_system_temp_directory_when_tmpdir_is_in_the_checkout
    original = ENV.fetch('TMPDIR', nil)
    Dir.mktmpdir('checkout') do |root|
      ENV['TMPDIR'] = root
      Shaka::Evidence::PhaseLog.with_file(root:) do |log|
        assert_path_exists log
        refute_includes File.realpath(log), "#{File.realpath(root)}#{File::SEPARATOR}"
      end
    end
  ensure
    ENV['TMPDIR'] = original
  end

  def test_validation_keeps_its_exit_status_when_a_phase_log_cannot_be_allocated
    with_checkout do |root, _base|
      ref = add_validate_local(root, <<~SH)
        #!/bin/sh
        test -z "$SHAKA_PHASE_LOG$SHAKA_MANAGED_PHASE_LOG" || exit 1
        exit 37
      SH
      result = without_phase_log { run_check(root, ref, command: 'validate_local', expected_exit: 1) }

      assert_equal 37, result.fetch('exit_code')
      refute result.key?('phases')
      refute result.fetch('inputs_changed')
    end
  end

  def test_validate_local_run_is_refused_until_the_trusted_ref_has_it
    with_checkout do |root, base|
      add_validate_local(root)
      _output, error = capture_io do
        assert_equal 1, Shaka::Evidence::Command.run(
          ['run', '--root', root, '--ref', base, '--repository', 'shakacode/shaka', '--command', 'validate_local']
        )
      end
      assert_includes error, 'validate_local is not configured for this repository'
    end
  end

  def test_validate_local_result_is_refused_when_the_trusted_ref_lacks_the_script
    with_checkout do |root, base|
      head = add_validate_local(root)
      validation = run_check(root, head, command: 'validate_local')
      with_results(validation:, review: review_check(root, head)) do |paths|
        verdict = verify(root, head, ref: base, **paths)
        assert_equal 'not_ready', verdict.fetch('status')
        assert_includes validation_entry(verdict).fetch('reasons'), 'expected repository validation command'
      end
    end
  end

  def test_validate_local_with_arguments_cannot_satisfy_repository_validation
    with_checkout do |root, _ref|
      ref = add_validate_local(root)
      validation = run_check(root, ref, command: 'validate_local', arguments: ['--', '--changed'])
      with_results(validation:, review: review_check(root, ref)) do |paths|
        entry = validation_entry(verify(root, ref, **paths))
        assert_equal 'superseded', entry.fetch('status')
        assert_includes entry.fetch('reasons'), 'repository validation used command arguments'
      end
    end
  end

  private

  def without_phase_log
    original = Dir.method(:mktmpdir)
    Dir.define_singleton_method(:mktmpdir) do |prefix, *arguments, &block|
      raise Errno::EACCES if prefix == 'shaka-phases'

      original.call(prefix, *arguments, &block)
    end
    yield
  ensure
    Dir.define_singleton_method(:mktmpdir, original)
  end

  def add_validate_local(root, source = "#!/bin/sh\nexit 0\n")
    path = File.join(root, '.agents/shaka/bin/validate-local')
    File.write(path, source)
    File.chmod(0o755, path)
    git(root, 'add', '-A')
    commit(root)
    git(root, 'rev-parse', 'HEAD')
  end

  def validation_entry(verdict) = verdict.fetch('checks').fetch('validation').first
end
