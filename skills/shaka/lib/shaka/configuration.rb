# frozen_string_literal: true

require_relative 'configuration/paths'
require_relative 'configuration/layout'
require_relative 'repository_config'
require_relative 'trusted_config_source'
require_relative 'configuration/sources'
require_relative 'configuration/private_source'
require_relative 'configuration/generated_files'
require_relative 'configuration/settings_preview'

module Shaka
  # Supported access to repository configuration. Worktree and trusted-commit reads
  # are deliberately separate; callers cannot turn a missing trusted file into a
  # checkout fallback. Explicit operation settings resolution also accepts a complete
  # private source without granting policy. RepositoryConfig and TrustedConfigSource remain focused internals.
  module Configuration
    extend Sources
    extend GeneratedFiles

    module_function

    def worktree(root:) = RepositoryConfig.load(root:)

    # ref is the caller-verified default-branch commit, not a candidate checkout ref.
    def private_source(root:, ref:) = PrivateSource.new(root:, ref:).resolve

    def trusted(root:, ref:, candidate_commands: true)
      TrustedConfigSource.load(root:, ref:, candidate_commands:)
    end

    # A preview or individual settings source cannot change the team’s approval label names or drop exclusions.
    def team_required_labels(root:, ref:) = team_merge(root:, ref:).fetch('required_labels', [])
    def team_hold_labels(root:, ref:) = team_merge(root:, ref:).fetch('hold_labels', [])
    def team_excluded_paths(root:, ref:) = team_config(root:, ref:)&.review&.fetch('local_excluded_paths', []) || []
    def team_merge(root:, ref:) = team_config(root:, ref:)&.merge || {}

    def team_config(root:, ref:)
      trusted(root:, ref:, candidate_commands: false) if ref && contract_at_commit?(root:, ref:)
    end
    private_class_method :team_merge, :team_config

    # Explicit task selections replace the complete configuration; private fallback
    # settings apply only when the repository has no shared setup.
    def resolve_source(root:, ref:, candidate_commands: true, allow_missing: false)
      sha = resolve_commit(root:, ref:, label: 'settings ref')
      preview = SettingsPreview.new(root:).status
      return preview_source(root:, ref: sha, preview:, candidate_commands:) if preview['settings_ref']

      standard_source(root:, ref: sha, candidate_commands:, allow_missing:)
    end

    def preview_source(root:, ref:, preview:, candidate_commands:)
      team_setup = Layout.commit(root:, sha: ref, allow_missing: true)
      trusted(root:, ref:, candidate_commands: false) if team_setup
      first_setup = preview['first_setup'] || !team_setup
      preview_ref = preview.fetch('settings_ref')
      config = SettingsPreview.load_config(root:, ref: preview_ref, candidate_commands:)
      config.merge['preference'] = Defaults.fetch('merge', 'preference') if first_setup
      [config, { trusted_ref: ref, preview_ref:, first_setup: }, 'preview/local']
    end
    private_class_method :preview_source

    def standard_source(root:, ref:, candidate_commands:, allow_missing:)
      source = private_source(root:, ref:)
      if source.trusted_source == 'absent' && !%w[complete absent].include?(source.status)
        raise Error, "Individual settings are not usable (#{source.status}): #{source.blockers.join('; ')}"
      end

      return [source.candidate_config, { private_source: source }, 'private/local'] if source.status == 'complete'

      config = trusted(root:, ref:, candidate_commands:) unless allow_missing && source.trusted_source == 'absent'
      [config, { trusted_ref: ref }, 'trusted/team']
    end

    private_class_method :standard_source

    def opening_prompt(root:, config:, ref:)
      key = RepositoryConfig::ReviewSchema::PROMPT_FILE
      configured_prompt(root:, config:, ref:, path: config.opening_check.fetch(key), label: "opening_check.#{key}")
    end

    # Reads a prompt from the commit its settings came from, or from individual setup's private tree.
    def configured_prompt(root:, config:, ref:, path:, label:)
      if config.sha || !PrivateInventory.private_path?(root:, path:)
        return TrustedConfigSource.new(root:).read_prompt(path, config.sha || ref, label)
      end

      private_prompt(root:, path:, label:)
    end

    # A conventional file in individual setup's tree may be missing or empty; the caller keeps its built-in prompt.
    def optional_private_prompt(root:, path:)
      private_prompt(root:, path:, label: path, optional: true) if File.file?(File.join(root, path))
    end

    # Reads instructions an individual setup keeps in its untracked settings directory.
    def private_prompt(root:, path:, label:, optional: false)
      full = File.realpath(File.expand_path(path, root))
      unless full.start_with?("#{File.realpath(root)}/#{PrivateInventory::DIRECTORY}/")
        raise Error, "#{label} must remain inside the private settings tree."
      end

      text = nil
      error = ReviewPrompt.file_error(File.size(full)) { text = File.binread(full) }
      return if optional && error == 'is empty'
      raise Error, "#{label} #{error}" if error

      text.force_encoding(Encoding::UTF_8)
    end

    def path(root, name)
      Paths.at(root, Paths::REPOSITORY_NAMES.fetch(name))
    end

    def command_path(root, name)
      Paths.at(root, Paths::COMMANDS.fetch(name.to_s))
    end

    def command_file?(root, name)
      File.file?(command_path(root, name))
    end

    # The bytes of a fixed command at the trusted commit, following a tracked symlink to its executable file.
    def trusted_command(root:, sha:, path:)
      resolved, entry = TrustedPathResolver.new(root:, sha:).resolve(path)
      raise Error, "#{path} at #{sha} must be a tracked executable file" unless entry == %w[100755 blob]

      read_at_commit(root:, sha:, path: resolved)
    end

    def contract_entry?(root)
      !Layout.worktree(root:, allow_missing: true).nil?
    end

    # Whether the Git checkout holding directory has no settings file, team or private. It walks up to the
    # nearest .git instead of running git, because git on PATH or the checkout's Git config may be candidate
    # code. A directory outside Git has no checkout to judge, and a settings entry that exists but cannot be
    # used is still present, so neither counts as a checkout without settings.
    def checkout_without_contract?(directory)
      top = File.expand_path(directory.to_s)
      top = File.dirname(top) until File.exist?(File.join(top, '.git')) || File.dirname(top) == top
      File.exist?(File.join(top, '.git')) && !contract_entry?(top)
    rescue Error, SystemCallError
      false
    end

    def contract_matches?(root, source)
      target = path(root, :CONTRACT)
      File.file?(target) && !File.symlink?(target) && File.read(target) == source
    end

    def contract_changed?(root, source)
      target = path(root, :CONTRACT)
      File.file?(target) && File.read(target) != source
    end
  end
end
