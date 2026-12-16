# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'open3'
require 'tmpdir'

# Builds baseline Git fixture trees once per test worker and copies them into each test's temporary
# directory. Rewriting paths inside copied Git config keeps every test isolated without repeating
# `git init`, `git commit`, `git clone`, or `gem build` on every test method.
module GitTemplateFixture
  LOCK = Mutex.new

  module_function

  # Returns the cached template directory for KEY, building it once inside this worker process.
  def fetch(key, &)
    LOCK.synchronize do
      reset_for_fork
      @templates[key] ||= build(&)
    end
  end

  # Copies a cached template file or directory into a not-yet-existing DESTINATION.
  def copy(source, destination)
    raise ArgumentError, "Destination already exists: #{destination}" if File.exist?(destination)

    FileUtils.mkdir_p(File.dirname(destination))
    return destination if File.directory?(source) && fast_copy_dir(source, destination)

    FileUtils.cp_r(source, destination)
    destination
  end

  # Rewrites literal template paths inside a copied repository's Git config to the test's own paths.
  def rewrite_git_config(repo_root, replacements)
    config = File.join(repo_root, '.git', 'config')
    config = File.join(repo_root, 'config') unless File.file?(config)
    ConfigPaths.rewrite(config, replacements)
  end

  # Populates an uninitialized working tree's .git directory from a cached initial commit matching its files.
  def initial_commit(root, message: 'trusted')
    raise ArgumentError, "Repository already initialized: #{root}" if File.exist?(File.join(root, '.git'))

    key = [:initial_commit, message, Tree.digest(root)]
    template = fetch(key) { |dir| build_initial_commit(dir, root, message:) }
    FileUtils.cp_r(File.join(template, 'repo', '.git'), File.join(root, '.git'))
  end

  # Runs Git without adding Minitest assertions, raising on failure.
  def run_git(repo, *)
    args = repo ? ['git', '-C', repo, *] : ['git', *]
    output, status = Open3.capture2e(*args)
    raise "git failed: #{output}" unless status.success?

    output
  end

  # Packs loose objects in a template repository so copying and teardown touch far fewer files.
  def repack(repo) = run_git(repo, 'repack', '-adql')

  # Reads HEAD from loose Git refs without spawning a subprocess, falling back to `git rev-parse HEAD`.
  def head_sha(root) = Tree.head_sha(root)

  def reset_for_fork
    return if @owner_pid == Process.pid

    pid = Process.pid
    root = Dir.mktmpdir("shaka-git-templates-#{pid}-")
    at_exit { FileUtils.rm_rf(root) if Process.pid == pid }
    @owner_pid = pid
    @root = root
    @templates = {}
    @sequence = 0
  end

  def build
    dir = File.join(@root, "tpl-#{@sequence += 1}")
    FileUtils.mkdir_p(dir)
    completed = false
    yield dir
    completed = true
    dir
  ensure
    FileUtils.rm_rf(dir) if dir && !completed
  end

  def build_initial_commit(dir, root, message:)
    repo = File.join(dir, 'repo')
    FileUtils.cp_r(root, repo)
    run_git(repo, 'init', '-q')
    run_git(repo, 'add', '-A')
    run_git(repo, '-c', 'user.name=Test', '-c', 'user.email=test@example.com', 'commit', '-qm', message)
  end

  # Uses APFS clonefile on macOS or GNU cp reflinks on Linux; falls back to FileUtils.cp_r elsewhere.
  def fast_copy_dir(source, destination)
    command = native_copy_command
    return false unless command

    _output, status = Open3.capture2e(*command, source, destination)
    return true if status.success?

    FileUtils.rm_rf(destination)
    false
  rescue SystemCallError
    FileUtils.rm_rf(destination)
    false
  end

  def native_copy_command
    return %w[cp -cRp] if RUBY_PLATFORM.include?('darwin')
    return %w[cp -a --reflink=auto] if RUBY_PLATFORM.include?('linux')

    nil
  end

  private_class_method :reset_for_fork, :build, :build_initial_commit, :fast_copy_dir, :native_copy_command

  # Rewrites literal path variants inside a copied repository's .git/config file.
  module ConfigPaths
    SPECIAL_UNQUOTED = /[\\"#;\t\b\n]|^\s|\s$/n
    GIT_ESCAPES = { '\\'.b => '\\\\'.b, '"'.b => '\\"'.b, "\t".b => '\\t'.b, "\b".b => '\\b'.b,
                    "\n".b => '\\n'.b }.freeze
    HEADER_LINE = /\A[ \t]*\[/n

    module_function

    def rewrite(config, replacements)
      updated = replacements.reduce(File.binread(config)) { |text, (from, to)| replace(text, from, to, config) }
      File.binwrite(config, updated)
    end

    def replace(text, from, to, config)
      return text if from == to

      header_needles = variants(from, subsection: true)
      value_needles = variants(from, subsection: false)
      updated = text.lines.map do |line|
        subsection = line.match?(HEADER_LINE)
        replace_line(line, subsection ? header_needles : value_needles, to, subsection:)
      end.join
      raise ArgumentError, "Template path #{from} not found in #{config}" if updated == text

      updated
    end

    def replace_line(line, needles, to, subsection:)
      needles.reduce(line) { |current, (needle, win)| substitute(current, needle, to, windows: win, subsection:) }
    end

    def substitute(text, needle, to, windows:, subsection:)
      return text unless text.include?(needle)

      pattern = Regexp.new("(?<quote>\"?)#{Regexp.escape(needle)}\\k<quote>", Regexp::FIXEDENCODING)
      text.gsub(pattern) { format_value(to, quoted: Regexp.last_match[:quote] == '"', windows:, subsection:) }
    end

    def format_value(to, quoted:, windows:, subsection:)
      raw = (windows ? to.tr('/', '\\') : to).b
      return format_subsection(raw, quoted:) if subsection
      return raw unless quoted || raw.match?(SPECIAL_UNQUOTED)

      "\"#{escape_quoted(raw)}\"".b
    end

    def format_subsection(raw, quoted:)
      escaped = escape_subsection(raw)
      quoted ? "\"#{escaped}\"".b : escaped
    end

    def variants(path, subsection:)
      roots = [path]
      roots << File.realpath(path) if File.exist?(path)
      roots.uniq.flat_map { |value| path_forms(value, subsection:) }.uniq(&:first).sort_by { -it.first.bytesize }
    end

    def path_forms(value, subsection:)
      slash = value.b
      forms = [[slash, false], [escape_for(slash, subsection:), false]]
      return forms unless RUBY_PLATFORM.match?(/mswin|mingw/)

      backslash = value.tr('/', '\\').b
      forms + [[backslash, true], [escape_for(backslash, subsection:), true]]
    end

    def escape_for(path, subsection:) = subsection ? escape_subsection(path) : escape_quoted(path)

    def escape_subsection(path) = path.b.gsub('\\'.b) { '\\\\'.b }.gsub('"'.b) { '\\"'.b }

    def escape_quoted(path)
      path.b.gsub(/[\\"\t\b\n]/n) { |char| GIT_ESCAPES.fetch(char) }
    end
  end

  # Digests non-Git working trees and reads loose HEAD refs without spawning Git.
  module Tree
    SHA = /\A\h{40}\z/

    module_function

    def digest(root)
      sha = Digest::SHA256.new
      Dir.glob('**/*', File::FNM_DOTMATCH, base: root).sort.each do |rel|
        digest_entry(sha, root, rel) unless skip_entry?(rel)
      end
      sha.hexdigest
    end

    def head_sha(root)
      loose_head(File.join(root, '.git')) || git_head(root)
    end

    def skip_entry?(rel)
      %w[. .. .git].include?(rel) || rel.end_with?('/.', '/..') || rel.start_with?('.git/')
    end

    def digest_entry(sha, root, rel)
      path = File.join(root, rel)
      stat = File.lstat(path)
      sha.update("#{rel}\0")
      return sha.update("L\0#{File.readlink(path)}\0") if stat.symlink?
      return sha.update("D\0") if stat.directory?

      bytes = File.binread(path)
      sha.update("F\0#{stat.mode & 0o777}\0#{bytes.bytesize}\0#{bytes}\0")
    end

    def loose_head(git_dir)
      head_file = File.join(git_dir, 'HEAD')
      return nil unless File.directory?(git_dir) && File.file?(head_file)

      resolve_head(git_dir, File.read(head_file).strip)
    end

    def resolve_head(git_dir, head)
      return head if head.match?(SHA)
      return nil unless head.start_with?('ref: ')

      ref_file = File.join(git_dir, head.delete_prefix('ref: '))
      sha = File.file?(ref_file) ? File.read(ref_file).strip : nil
      sha if sha&.match?(SHA)
    end

    def git_head(root)
      output, status = Open3.capture2('git', '-C', root, 'rev-parse', 'HEAD')
      raise 'fixture has no HEAD commit' unless status.success?

      output.strip
    end
  end
end
