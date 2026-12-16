# frozen_string_literal: true

require 'rubygems/package'
require 'digest'
require_relative 'support/git_template_fixture'

# Builds the baseline release checkout, bare remote, gem artifact, and validation evidence once per worker.
class ReleasePreflightTemplate
  ROOT = File.expand_path('..', __dir__)
  ENTRIES = %w[source origin.git notes.md release.gem validation.json].freeze

  def self.fetch
    GitTemplateFixture.fetch(:release_preflight) { |dir| new(dir).build }
  end

  def self.capture_validation(root:, head:)
    require_relative '../skills/shaka/lib/shaka/evidence/result'
    _config, settings, source_kind, public_settings = Shaka::Evidence::Inputs.capture(
      root:, ref: head, repository: 'shakacode/shaka',
      task_overrides: { 'command' => 'validate', 'arguments' => [] }
    )
    tree = run_in(root, 'git', 'rev-parse', 'HEAD^{tree}').strip
    evidence_body(tree:, settings:, source_kind:, head:, public_settings:)
  end

  def self.evidence_body(tree:, settings:, source_kind:, head:, public_settings:)
    { 'kind' => 'validation', 'command' => 'validate', 'status' => 'completed',
      'exit_code' => 0, 'tested_tree' => tree, 'tree_after' => tree, 'inputs_changed' => false,
      'settings' => settings, 'settings_after' => settings, 'source_kind' => source_kind,
      'source_ref' => head, 'repository' => 'shakacode/shaka', 'public_settings' => public_settings,
      'task_overrides' => { 'command' => 'validate', 'arguments' => [] } }
  end

  def self.run_in(chdir, *)
    output, error, status = Open3.capture3(*, chdir:)
    raise "Template build failed: #{error}" unless status.success?

    output
  end

  def initialize(directory)
    @directory = directory
    @root = File.join(directory, 'source')
    @remote = File.join(directory, 'origin.git')
  end

  def build
    run_in(@directory, 'git', 'clone', '--quiet', '--shared', ROOT, @root)
    run_in(@root, 'git', 'checkout', '-B', 'main')
    prepare_version
    prepare_artifact
    File.write(File.join(@directory, 'head'), "#{@head}\n")
  end

  private

  def prepare_version
    File.write(File.join(@root, 'skills/shaka/lib/shaka/version.rb'),
               "module Shaka\n  VERSION = '0.1.0.pre.99'\nend\n")
    prepare_notes
    run_in(@root, 'git', 'add', '.')
    run_in(@root, 'git', '-c', 'user.name=Release Test', '-c', 'user.email=test@example.com', 'commit', '-qm',
           'Release fixture')
    @head = run_in(@root, 'git', 'rev-parse', 'HEAD').strip
    prepare_remote
  end

  def prepare_notes
    File.write(File.join(@directory, 'notes.md'), "A tested prerelease.\n")
    File.write(File.join(@root, 'CHANGELOG.md'),
               "# Changelog\n\n## [0.1.0.pre.99]\n\nA tested prerelease.\n\n[0.1.0.pre.99]: https://example.com/release\n")
  end

  def prepare_remote
    run_in(@root, 'git', 'clone', '--bare', '--no-local', '--quiet', @root, @remote)
    run_in(@root, 'git', 'remote', 'set-url', 'origin', @remote)
    run_in(@root, 'git', 'config', "url.#{@remote}.insteadOf", 'https://github.com/shakacode/shaka.git')
    GitTemplateFixture.repack(@root)
  end

  def prepare_artifact
    run_in(@root, 'gem', 'build', 'shaka.gemspec', '--output', File.join(@directory, 'release.gem'))
    evidence = self.class.capture_validation(root: @root, head: @head)
    File.write(File.join(@directory, 'validation.json'), JSON.generate(evidence))
  end

  def run_in(chdir, *) = self.class.run_in(chdir, *)
end

module ReleasePreflightHelpers
  ROOT = ReleasePreflightTemplate::ROOT
  COMMAND = File.join(ROOT, 'bin/release-preflight')

  def setup
    @directory = Dir.mktmpdir('release-preflight')
    @root = File.join(@directory, 'source')
    @remote = File.join(@directory, 'origin.git')
    @notes = File.join(@directory, 'notes.md')
    @gem = File.join(@directory, 'release.gem')
    @validation = File.join(@directory, 'validation.json')
    materialize_release_template
  end

  def teardown = FileUtils.remove_entry(@directory)

  private

  def materialize_release_template
    template = ReleasePreflightTemplate.fetch
    ReleasePreflightTemplate::ENTRIES.each do |entry|
      GitTemplateFixture.copy(File.join(template, entry), File.join(@directory, entry))
    end
    GitTemplateFixture.rewrite_git_config(@root, { File.join(template, 'origin.git') => @remote })
    GitTemplateFixture.rewrite_git_config(@remote, { File.join(template, 'source') => @root })
    @head = @template_head = File.read(File.join(template, 'head')).strip
    @template_validation = File.read(File.join(template, 'validation.json'))
    @evidence = JSON.parse(@template_validation)
  end

  def write_validation
    return restore_template_validation if @template_validation && @head == @template_head

    @evidence = ReleasePreflightTemplate.capture_validation(root: @root, head: @head)
    File.write(@validation, JSON.generate(@evidence))
  end

  def restore_template_validation
    @evidence = JSON.parse(@template_validation)
    File.write(@validation, @template_validation)
  end

  def capture(**)
    Open3.capture3(RbConfig.ruby, COMMAND, '--commit', @head, '--gem', @gem,
                   '--validation', @validation, '--notes', @notes,
                   '--shaka', @shaka || File.join(ROOT, 'skills/shaka/scripts/shaka'), chdir: @root, **)
  end

  def preflight
    output, error, status = capture
    assert_predicate status, :success?, error
    JSON.parse(output)
  end

  def assert_refused(message)
    output, error, status = capture
    refute_predicate status, :success?, output
    assert_empty output
    assert_includes error, message
  end

  def execute(*)
    output, error, status = Open3.capture3(*, chdir: File.directory?(@root) ? @root : @directory)
    assert_predicate status, :success?, error
    output
  end
end
