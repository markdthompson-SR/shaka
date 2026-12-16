# frozen_string_literal: true

require 'open3'
require_relative '../error'
require_relative '../publication_settings_guard'
require_relative '../rendering_load_order'
require_relative 'text'

module Shaka
  # Self-hosted previews keep evidence verification, guards, and GitHub writes installed and load the other renderers.
  module RenderingPreview
    REPOSITORY = 'shakacode/shaka'
    DIRECTORY = 'skills/shaka/lib/shaka/publication/'
    OTHER_RENDERERS = %w[walkthrough/ local_review/comment.rb local_review/comment_part.rb
                         local_review/loop_comment.rb local_review/history.rb local_review/triage_history.rb
                         local_review/summary.rb local_review/assessment_view.rb local_review/attention.rb
                         local_review/commit_section.rb local_review/usage.rb
                         local_review/bound.rb local_review/budget.rb local_review/fallback.rb local_review/triage.rb
                         local_review/publisher.rb local_review/public_triage.rb local_review/triage_changes.rb
                         post_implementation/publication.rb post_implementation/execution_text.rb
                         post_implementation/adequacy.rb post_implementation/publisher_identity.rb
                         post_implementation/history.rb post_implementation/auto_merge_preview.rb
                         post_implementation/disposition.rb post_implementation/merge_warning.rb]
                      .map { |path| "skills/shaka/lib/shaka/#{path}" }.freeze
    # Every other Ruby file directly in DIRECTORY previews from the head. These stay installed because they guard
    # the PR or run after its description renders, inside the GitHub write or a refusal of it: the loader, the
    # configuration guard, the write with its region markers and rendering check, and the merge
    # warning and decisions check that follow rendering. Ruby keeps these files from loading; another head file
    # could still reopen their modules, which is why only same-repository heads whose diff was inspected preview.
    INSTALLED = %w[rendering_preview feature_guard publishing managed_region rendered_prose
                   merge_warning_region checkpoint_recommendation].map { |name| "#{DIRECTORY}#{name}.rb" }.freeze
    MARKER = /<!-- shaka:rendering-preview ([0-9a-f]{40}) -->/

    module_function

    def publish(options, pull, github, &)
      root = options[:rendering_preview_root]
      return yield unless root
      unless pull.dig('head', 'repo', 'full_name').to_s.casecmp?(github.repository)
        raise Error, 'Rendering preview requires a same-repository PR.'
      end

      verify_supported!(github)
      render(root:, head: pull.dig('head', 'sha'), repository: github.repository, &)
    end

    def render(root:, head:, repository:)
      raise Error, 'Rendering previews are only supported for shakacode/shaka.' unless repository.casecmp?(REPOSITORY)
      raise Error, 'Rendering preview needs a full commit SHA.' unless head.to_s.match?(/\A[0-9a-f]{40}\z/)
      raise Error, 'Rendering preview checkout does not name the live head.' unless git(root, 'rev-parse',
                                                                                        'HEAD').strip == head

      prose = PublicationText.method(:prose)
      load_renderers(root, head)
      "#{yield}\n<!-- shaka:rendering-preview #{head} -->\n"
    ensure
      # The write's table check follows rendering; it counts tables with the installed filter, not the head's.
      PublicationText.define_singleton_method(:prose, prose) if prose
    end

    # Loading reopens PublicationSettings, so a head that redefines its evidence or policy methods is refused.
    def load_renderers(root, head)
      # Load every installed renderer as the CLI does: the head copies are stripped of requires and rely on them.
      installed_files.each { |path| require File.join(__dir__, File.basename(path)) }
      installed = PublicationSettingsGuard.snapshot
      sources(root, head).each { |path, source| load_renderer(path, source) }
      return unless PublicationSettingsGuard.changed?(installed)

      raise Error, 'Rendering preview refused: the PR head redefines settings verification or policy; ' \
                   'rebase it onto the default branch.'
    end

    # This check belongs to Shaka's own PRs, not to projects that use Shaka. A preview shows only the head files it
    # loads, so a file it keeps installed or cannot load owes none on its own.
    def required?(github) = (changed_renderers(github) - INSTALLED).any? { |path| previewable?(path) }

    # The changed files a preview, owed or not, leaves unseen, so a handoff can name them.
    def kept_installed(github) = changed_renderers(github) & INSTALLED

    def no_preview(github) = changed_renderers(github).reject { |path| previewable?(path) }

    # A description marker cannot attest to another artifact's rendering, so a change with nothing to load is refused.
    # Beside a file it loads, the preview runs: handoff owes it, and names the others so the marker claims only this.
    def verify_supported!(github)
      unsupported = no_preview(github)
      return if unsupported.empty? || required?(github)

      raise Error, "Rendering preview does not yet load: #{unsupported.join(', ')}. " \
                   "It previews only the Ruby files directly in #{DIRECTORY}."
    end

    def changed_renderers(github)
      return [] unless github.repository.casecmp?(REPOSITORY)

      page = 1
      paths = []
      loop do
        files = github.api_list("repos/#{github.repository}/pulls/#{github.number}/files?per_page=100&page=#{page}")
        paths.concat(files.map { |file| file.fetch('filename') }.select { |path| rendering_path?(path) })
        return paths if files.size < 100

        page += 1
      end
    end

    def current?(body, head) = body.to_s.scan(MARKER).flatten == [head]

    def invalidate(body) = body.to_s.gsub(MARKER, '')

    def rendering_path?(path)
      path.start_with?(DIRECTORY) || OTHER_RENDERERS.any? do |renderer|
        renderer.end_with?('/') ? path.start_with?(renderer) : path == renderer
      end
    end

    def previewable?(path) = File.dirname(path) == DIRECTORY.chomp('/') && path.end_with?('.rb')

    # The installed copy never stands in for a renderer the head lacks.
    def sources(root, head)
      present = head_files(root, head)
      missing = installed_files - present
      raise Error, "Rendering preview refused: the head lacks installed #{missing.join(', ')}." unless missing.empty?

      code = (present - INSTALLED).to_h { |path| [path, git(root, 'show', "#{head}:#{path}")] }
      RenderingLoadOrder.call(code, present, DIRECTORY).to_h { |path| [path, code.fetch(path)] }
    end

    def installed_files = Dir[File.join(__dir__, '*.rb')].map { |file| "#{DIRECTORY}#{File.basename(file)}" }

    # Regular files only: ls-tree also lists subdirectories and symbolic links.
    def head_files(root, head)
      entries = git(root, 'ls-tree', '-z', head, '--', DIRECTORY).split("\0").map { it.split("\t", 2) }
      entries.filter_map { |mode, path| path if mode.start_with?('100') && previewable?(path) }
    end

    def git(root, *)
      output, error, status = Open3.capture3('git', '-C', root, *)
      raise Error, "Cannot read rendering preview: #{error.strip}" unless status.success?

      output
    end

    # Dependencies, evidence checks, and installation identity stay installed. Only these
    # class/module bodies come from the reviewed commit, never the candidate CLI or policy.
    def load_renderer(path, source)
      code = source.lines.map { |line| line.match?(RenderingLoadOrder::REQUIRE) ? "\n" : line }.join
      previous = $VERBOSE
      $VERBOSE = nil
      eval(code, TOPLEVEL_BINDING, path, 1) # rubocop:disable Security/Eval
    ensure
      $VERBOSE = previous
    end

    private_class_method :git, :sources, :installed_files, :head_files, :load_renderers, :load_renderer,
                         :changed_renderers, :previewable?, :rendering_path?, :verify_supported!
  end
end
