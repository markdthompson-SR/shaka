# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'repository_fixture'
require 'shaka/configuration'

# Production files allowed to read or write files directly.
module ConfigurationBoundaryFileIO
  OTHER_FILE_IO = %w[
    hosts/antigravity_chat_name.rb hosts/antigravity_towers.rb hosts/antigravity_towers/transcript.rb
    hosts/codex_wake.rb trial/prepare.rb trial/command.rb install/display.rb install/checkout.rb install/official.rb
    local_review/usage.rb doctor/installation_identity.rb doctor/cursor_stop_hook.rb local_review/ledger_running.rb
    enforcement_config.rb evidence/command.rb evidence/verification.rb executable_file.rb installer.rb
    install/source.rb install/tree.rb install/checkout_git.rb
    install/link_lock.rb install/package.rb install/package_verification.rb install/version.rb local_review/ledger.rb
    post_implementation.rb post_implementation_report.rb post_implementation_runner.rb usage/cursor_usage_refresh.rb
    local_review.rb local_review/cli.rb local_review/comment.rb local_review/path_guard.rb local_review/shebang.rb
    local_review/report_check.rb local_review/runner.rb local_review/openrouter.rb usage/openrouter_usage.rb doctor.rb
    merge_tree_proof.rb opening_parse.rb opening_check.rb local_review/bundle.rb call_log.rb install/directory_safety.rb
    opening_verdict_cache.rb recommendation.rb repos/home.rb review_prompt.rb usage/claude_usage.rb usage/codex_usage.rb
    usage/cursor_usage_store.rb usage/opencode_usage.rb usage/pi_usage.rb usage/rate_card.rb pr_watch/command.rb
    checkpoint.rb workflow_config.rb seam/private_recovery.rb seam/private_recovery/copies.rb update_check.rb
    seam/private_recovery/preparation.rb seam/private_recovery/rotation.rb seam/private_recovery/identity.rb defaults.rb
    seam/private_recovery/exclusion.rb
    seam/private_recovery/seed.rb seam/private_seed.rb ui_check.rb install/refusal.rb install/ruby_record.rb
    install/status_checkout.rb install/status_inventory.rb install/checkout_record.rb install/take_over.rb
    update_check/cache.rb install/session_hook.rb ruby_requirement.rb startup_notice/marks.rb
    evidence/machine_facts.rb evidence/phase_log.rb local_review/custom_instructions.rb local_review/commit_export.rb
    canary/body.rb canary/cli.rb canary/gate.rb canary/run.rb canary/text.rb publication/time_zone.rb
    publication/comment_attachments.rb
    doctor/companion_skills.rb evidence/trusted_command.rb packaged_text.rb local_review/codex_home.rb
    local_review/gemini.rb local_review/opencode.rb usage/antigravity_print_result.rb install/antigravity_plugin.rb
    install/antigravity_plugin_discovery.rb install/antigravity_plugin_verification.rb finish/command.rb
    ui_check/composer.rb ui_check/composer_parts.rb
  ].freeze
end

class ConfigurationBoundaryTest < Minitest::Test
  include RepositoryConfigTestHelpers
  include ConfigurationBoundaryFileIO

  ROOT = File.expand_path('../skills/shaka/lib/shaka', __dir__)
  INTERNAL = %w[configuration.rb repository_config.rb trusted_config_source.rb].freeze
  OTHER_PATHS = %w[install/locations.rb install/official.rb install/official_links.rb install/status_inventory.rb
                   merge_review_comparison.rb seam/initializer_readme.rb seam/pointer.rb canary/run.rb].freeze
  # Preview reads pinned renderer source; configuration still goes through its existing owner.
  OTHER_GIT_READ = %w[local_review/criteria.rb local_review/commit_export.rb
                      publication/rendering_preview.rb].freeze

  def test_public_paths_remain_concrete_and_independent
    paths = Shaka::Configuration::Paths
    assert_equal '.agents/shaka/config.yml', paths::CONTRACT
    assert_equal %w[.agents .agents/shaka/bin], [paths::DIRECTORY, paths::COMMAND_DIRECTORY]
    assert_equal '.agents/shaka.md', paths::POINTER
    assert_equal '~/.agents/trusted-github-actors.yml', paths::MACHINE_ALLOWLIST
    assert_equal '.agents/shaka/trusted-github-actors.yml', paths::REPOSITORY_ALLOWLIST
    assert_equal '.agents/shaka/bin/validate', paths::REQUIRED_COMMANDS.fetch('validate')
    assert_equal '.agents/shaka/bin/validate-local', paths::OPTIONAL_COMMANDS.fetch('validate_local')
    assert_equal '.agents/shaka/bin/trigger-hosted-ci', paths::OPTIONAL_COMMANDS.fetch('trigger_hosted_ci')
  end

  def test_repository_path_lookup_rejects_machine_and_command_collections
    assert_equal '/repo/.agents/shaka/config.yml', Shaka::Configuration.path('/repo', :CONTRACT)
    assert_raises(KeyError) { Shaka::Configuration.path('/repo', :MACHINE_ALLOWLIST) }
    assert_raises(KeyError) { Shaka::Configuration.path('/repo', :COMMANDS) }
  end

  def test_generated_file_reader_rejects_arbitrary_paths
    error = assert_raises(Shaka::Error) do
      Shaka::Configuration.generated_text(root: '/repo', path: '/repo/other.yml')
    end

    assert_includes error.message, 'Not a generated configuration path'
  end

  def test_trusted_read_never_uses_a_valid_worktree_as_fallback
    with_repository do |root|
      File.write(File.join(root, 'README.md'), "Fixture\n")
      commit_fixture(root, 'README.md')

      assert_instance_of Shaka::RepositoryConfig, Shaka::Configuration.worktree(root:)

      error = assert_raises(Shaka::Error) { Shaka::Configuration.trusted(root:, ref: 'HEAD') }

      assert_includes error.message, 'Cannot read .agents/shaka/config.yml'
    end
  end

  def test_invalid_trusted_contract_does_not_use_valid_worktree
    with_repository do |root|
      contract = File.join(root, '.agents/shaka/config.yml')
      valid = File.read(contract)
      File.write(contract, "review: [invalid\n")
      commit_fixture(root, '.')
      File.write(contract, valid)

      assert_instance_of Shaka::RepositoryConfig, Shaka::Configuration.worktree(root:)
      error = assert_raises(Shaka::Error) { Shaka::Configuration.trusted(root:, ref: 'HEAD') }
      assert_includes error.message, 'Invalid .agents/shaka/config.yml'
    end
  end

  def test_production_config_access_has_one_owner
    violations = Dir.glob(File.join(ROOT, '**/*.rb')).filter_map { |file| boundary_violation(file) }

    assert_empty violations, violations.join("\n")
  end

  private

  def commit_fixture(root, path)
    system('git', '-C', root, 'init', '--quiet', exception: true)
    system('git', '-C', root, 'add', path, exception: true)
    system('git', '-C', root, '-c', 'user.name=Test', '-c', 'user.email=test@example.com',
           'commit', '--quiet', '-m', 'Trusted fixture', exception: true)
  end

  def boundary_violation(file)
    relative = file.delete_prefix("#{ROOT}/")
    return if INTERNAL.include?(relative) || relative.start_with?('configuration/', 'repository_config/')

    findings = source_findings(relative, File.read(file))
    "#{relative}: #{findings.join(', ')}" unless findings.empty?
  end

  def source_findings(relative, source) = path_findings(relative, source) + access_findings(relative, source)

  def path_findings(relative, source)
    findings = []
    findings << 'path literal' if source.include?('.agents') && !OTHER_PATHS.include?(relative)
    findings << 'contract alias' if source.include?('RepositoryConfig::PATH')
    findings
  end

  def access_findings(relative, source)
    findings = []
    direct_read = /File\.(?:read|binread|write)\([^\n]*(?:CONTRACT|SEAM|POINTER_PATH)/
    findings << 'direct contract read' if source.match?(direct_read)
    direct_access = source.match?(/File\.(?:read|binread|write|open)\(/)
    findings << 'unclassified file access' if direct_access && !OTHER_FILE_IO.include?(relative)
    git_read = source.match?(/['"](?:show|cat-file)['"]/) && !OTHER_GIT_READ.include?(relative)
    findings << 'unclassified Git read' if git_read && relative != 'trusted_path_resolver.rb'
    findings
  end
end
