# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'seam_check_helpers'

class SeamTest < Minitest::Test
  include SeamCheckHelpers

  COMMAND = SeamCheckHelpers::COMMAND

  def test_help_succeeds
    output, error, status = Open3.capture3(*COMMAND, 'seam', 'check', '--help')

    assert_predicate status, :success?, error
    assert_includes output, 'shaka seam check'
    assert_includes output, 'shaka seam init'
    assert_includes output, 'shaka seam pointer'
  end

  def test_help_before_the_operation_succeeds
    output, error, status = Open3.capture3(*COMMAND, 'seam', '--help')

    assert_predicate status, :success?, error
    assert_includes output, 'shaka seam check'
    assert_includes output, 'shaka seam pointer'
  end

  def test_check_can_read_policy_from_a_trusted_git_ref
    with_repository do |root|
      commit_repository(root)
      path = File.join(root, '.agents/shaka/config.yml')
      File.write(path, File.read(path).sub('preference: auto', 'preference: ask'))
      assert_equal 'auto', check_config(root, '--ref', 'HEAD').dig('merge', 'preference')
    end
  end

  def test_candidate_cannot_activate_optional_commands_missing_from_the_trusted_ref
    with_repository do |root|
      commit_repository(root)
      write_command(root, 'validate-local')
      write_command(root, 'trigger-hosted-ci')

      commands = check_config(root, '--ref', 'HEAD').fetch('commands')
      refute commands.key?('validate_local')
      refute commands.key?('trigger_hosted_ci')
    end
  end

  def test_trusted_optional_command_missing_from_the_candidate_is_not_configured
    with_repository do |root|
      write_command(root, 'validate-local')
      commit_repository(root)
      FileUtils.rm(File.join(root, '.agents/shaka/bin/validate-local'))

      commands = check_config(root, '--ref', 'HEAD').fetch('commands')
      refute commands.key?('validate_local')
      assert_equal '.agents/shaka/bin/validate', commands.fetch('validate')
    end
  end

  def test_trusted_optional_commands_are_exposed_at_fixed_paths
    with_repository do |root|
      write_command(root, 'validate-local')
      write_command(root, 'trigger-hosted-ci')
      commit_repository(root)

      commands = check_config(root, '--ref', 'HEAD').fetch('commands')
      assert_equal '.agents/shaka/bin/validate-local', commands.fetch('validate_local')
      assert_equal '.agents/shaka/bin/trigger-hosted-ci', commands.fetch('trigger_hosted_ci')
    end
  end

  def test_a_trusted_hosted_ci_trigger_requires_trusted_local_validation
    with_repository do |root|
      write_command(root, 'trigger-hosted-ci')
      commit_repository(root)

      _output, error, status = Open3.capture3(*COMMAND, 'seam', 'check', '--root', root, '--ref', 'HEAD')
      refute_predicate status, :success?
      assert_includes error, '.agents/shaka/bin/trigger-hosted-ci requires .agents/shaka/bin/validate-local'
    end
  end
end

class SeamPointerTest < Minitest::Test
  COMMAND = SHAKA_COMMAND

  # Break: a copy-ready AGENTS.md pointer that omits --ref would be pasted as
  # trusted policy loading, which is the Control Plane Flow failure mode.
  def test_pointer_renders_trust_safe_agents_guidance
    output, error, status = Open3.capture3(*COMMAND, 'seam', 'pointer')

    assert_predicate status, :success?, error
    assert_empty error
    assert_trust_safe_pointer(output)
  end

  def test_check_refuses_the_local_review_agent_init_option
    _output, error, status = Open3.capture3(*COMMAND, 'seam', 'check', '--local-review-agent', 'openai/codex')

    refute_predicate status, :success?
    assert_includes error, 'init options do not apply to check'
  end

  def test_pointer_refuses_check_and_init_options
    _output, error, status = Open3.capture3(*COMMAND, 'seam', 'pointer', '--ref', 'HEAD')

    refute_predicate status, :success?
    assert_includes error, 'pointer'
  end

  def test_init_refuses_the_pointer_readme_option
    Dir.mktmpdir do |root|
      _output, error, status = Open3.capture3(*COMMAND, 'seam', 'init', '--root', root, '--readme')

      refute_predicate status, :success?
      assert_includes error, '--readme applies only to pointer'
      assert_empty Dir.children(root)
    end
  end

  def test_check_refuses_the_pointer_readme_option
    _output, error, status = Open3.capture3(*COMMAND, 'seam', 'check', '--readme')

    refute_predicate status, :success?
    assert_includes error, '--readme applies only to pointer'
  end

  private

  def assert_trust_safe_pointer(output)
    commands = output.scan(/`([^`]+)`/).flatten

    assert_includes output, '## Shaka configuration'
    assert_includes commands, 'gh repo view --json owner,visibility,defaultBranchRef'
    assert_includes commands, 'shaka repo view OWNER/REPO'
    assert_includes commands, 'shaka seam check --root . --ref SHA'
    assert_includes commands, 'shaka seam check --root . --local'
    refute_includes output, 'Shaka V2'
  end
end
