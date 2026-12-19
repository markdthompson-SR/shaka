# frozen_string_literal: true

require_relative '../trusted_path_resolver'

module Shaka
  class Seam
    # Shaka refuses committed scripts without Git's execute bit. Where core.fileMode is false, as Git
    # sets it on Windows, a plain `git add` never records that bit, so a first team setup stages the scripts
    # it just created with it. Once HEAD or the index holds any setup script, it leaves the index alone.
    module InitializerGitModes
      private

      def missing_wrappers
        Initializer::LAYOUT.required.values.reject { File.exist?(Configuration::Paths.at(@root, it)) }
      end

      def stage_created_wrappers(created)
        return if created.empty? || git('config', '--type=bool', 'core.fileMode').first.strip != 'false'

        stage_executable(created) if scripts_in_git.empty?
      rescue Error => e
        report_unstaged(created, e.message)
      end

      # The first query lists scripts in the index; the second adds ones HEAD has and the index dropped.
      def scripts_in_git
        [%w[ls-files], %w[diff --cached --name-only --no-renames]].flat_map do |query|
          output, error, status = git(*query, '--', *Initializer::LAYOUT.required.values)
          raise Error, error unless status.success?

          output.lines(chomp: true)
        end
      end

      # Git stages the paths it accepts even when it refuses others, so a failure reports both groups.
      def stage_executable(paths)
        _output, error, status = git('add', '--chmod=+x', '--', *paths)
        staged = status.success? ? paths : paths & git('ls-files', '--', *paths).first.lines(chomp: true)
        report_staged(staged) if staged.any?
        report_unstaged(paths - staged, error) unless status.success?
      end

      def report_staged(paths)
        warn "shaka: seam init staged #{paths.join(', ')}, because Git here does not record that a script is " \
             'executable unless told to. It committed nothing; commit them with the other generated files.'
      end

      def report_unstaged(paths, error)
        warn "shaka: seam init could not stage the generated scripts. Git said: #{error.strip}\n" \
             "Fix that first. #{TrustedPathResolver.record_execute_bit(paths)}"
      end
    end
  end
end
