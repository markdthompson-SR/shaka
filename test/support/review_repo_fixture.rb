# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# A Git repository with one change to review, and a bin directory for stand-in reviewer CLIs.
module GeminiReviewRepoFixture
  COMMAND = SHAKA_COMMAND
  CONVERSATION = '11111111-1111-4111-8111-111111111111'
  USAGE = { 'input_tokens' => 10_000, 'output_tokens' => 500, 'thinking_tokens' => 200,
            'cache_read_tokens' => 4_000, 'total_tokens' => 10_500 }.freeze

  private

  def with_gemini_repo
    Dir.mktmpdir('shaka-gemini-repo-') do |raw_root|
      root = File.realpath(raw_root)
      Dir.mktmpdir('shaka-gemini-bin-') do |raw_bin|
        bin = File.realpath(raw_bin)
        base, head = init_repo(root)
        yield({ root:, base:, head:, bin: })
      end
    end
  end

  def init_repo(root)
    setup_git(root)
    base = commit_file(root, 'example.txt', "before\n", 'base')
    head = commit_file(root, 'example.txt', "after\n", 'change')
    [base, head]
  end

  def setup_git(root)
    git!(root, 'init', '-q')
    git!(root, 'config', 'user.email', 'test@example.com')
    git!(root, 'config', 'user.name', 'Test')
    File.write(File.join(root, '.gitignore'), "/trace.json\n/untracked.txt\n")
    File.write(File.join(root, 'AGENTS.md'), "SECRET_RULE: never load me\n")
  end

  def commit_file(root, name, content, message)
    File.write(File.join(root, name), content)
    git!(root, 'add', '.')
    git!(root, 'commit', '-qm', message)
    git!(root, 'rev-parse', 'HEAD').strip
  end

  def git!(root, *args)
    output, error, status = Open3.capture3(TEST_GIT, '-C', root, *args)
    raise "git #{args.join(' ')} failed: #{error}" unless status.success?

    output
  end

  def write_executable(dir, name, content)
    path = File.join(dir, name)
    File.write(path, content)
    File.chmod(0o700, path)
    path
  end

  def run_gemini_review(repo, env: {}, **options)
    path = "#{repo[:bin]}:#{ENV.fetch('PATH')}"
    args = gemini_review_args(repo, options)
    Open3.capture3({ 'PATH' => path }.merge(env), *args)
  end

  def gemini_review_args(repo, options)
    args = [*COMMAND, 'review', 'run', '--root', repo[:root], '--base', repo[:base], '--head', repo[:head],
            '--reviewer', 'agy', '--criteria-ref', repo[:base]]
    effort = options.fetch(:effort, 'medium')
    args.push('--effort', effort) if effort
    args.push('--model', options[:model]) if options[:model]
    args.push('--timeout-seconds', options[:timeout_seconds].to_s) if options[:timeout_seconds]
    args
  end

  def cleanup_artifacts(result)
    return unless result.is_a?(Hash)

    %w[report usage diagnostic_path].each do |key|
      path = result[key]
      File.unlink(path) if path && File.exist?(path)
    end
  end
end
