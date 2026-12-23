# frozen_string_literal: true

require_relative '../test_helper'
require_relative 'git_template_fixture'
require_relative '../../lib/shaka_docs/navigation_check'
require 'json'
require 'stringio'
require 'tmpdir'
require 'fileutils'
require 'open3'

module DocsNavigationFixture
  # Matches Process::Status#success? for in-process runs of ShakaDocs::NavigationCheck.
  Result = Data.define(:exitstatus) do
    def success? = exitstatus.zero?
  end

  # Repository-local variables reported by git rev-parse --local-env-vars; keep global config.
  GIT_ROUTING = %w[GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_CONFIG GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT
                   GIT_OBJECT_DIRECTORY GIT_DIR GIT_WORK_TREE GIT_IMPLICIT_WORK_TREE GIT_GRAFT_FILE
                   GIT_INDEX_FILE GIT_NO_REPLACE_OBJECTS GIT_REPLACE_REF_BASE GIT_PREFIX GIT_SHALLOW_FILE
                   GIT_COMMON_DIR].freeze

  def check(sidebar, page = '# What to expect', files = {})
    saved = GIT_ROUTING.to_h { |name| [name, ENV.delete(name)] }
    Dir.mktmpdir do |repository|
      prepare_fixture(repository, sidebar, page, files)
      yield repository if block_given?
      run_docs_check(File.join(repository, 'docs'))
    end
  ensure
    saved.each { |name, value| ENV[name] = value }
  end

  def run_docs_check(docs)
    out = StringIO.new
    err = StringIO.new
    status = ShakaDocs::NavigationCheck.run(docs, out:, err:)
    [out.string, err.string, Result.new(exitstatus: status)]
  end

  def create_symlink(target, path)
    File.symlink(target, path)
  rescue NotImplementedError, Errno::EPERM, Errno::EACCES
    skip 'Real symlink creation is unavailable'
  end

  def prepare_fixture(repository, sidebar, page, files)
    tree = { 'docs/expected-experience.md' => page, 'docs/sidebars.json' => JSON.generate(sidebar) }
    tree.merge(files).each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(repository, path)))
      File.write(File.join(repository, path), text)
    end
    init_fixture_git(repository)
  end

  def init_fixture_git(repository)
    template = GitTemplateFixture.fetch(:empty_git_repo) { |dir| GitTemplateFixture.run_git(nil, 'init', '-q', dir) }
    FileUtils.cp_r(File.join(template, '.git'), File.join(repository, '.git'))
    raise 'Fixture Git directory was not created' unless File.directory?(File.join(repository, '.git'))
  end

  SETTINGS = <<~MARKDOWN
    # Settings
    ## Add a second reviewer
    ## `review.ci_review_wait`
    ## Examples
    ## Examples
    ### See [the guide](#examples) first
    <a id="opening_check"></a>
    ```text
    ## Not a heading
    ```
  MARKDOWN

  def check_links(page, files = {})
    check({ 'docsSidebar' => %w[expected-experience settings] }, page, { 'docs/settings.md' => SETTINGS }.merge(files))
  end
end
