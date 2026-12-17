# frozen_string_literal: true

require 'json'
require_relative 'product_install'
require_relative 'session'

# Product paths that start other programs, run the way a PowerShell or cmd user starts Shaka:
# Ruby itself, with no Git Bash in between and none of Git's or MSYS2's Unix tools on PATH.
# `evidence_run` and `review_run` scope PATH further to avoid Ruby 3.4.6's Windows crash.
class WindowsProduct < WindowsSession
  include WindowsProductInstall

  START_TESTS = %w[test/windows_helper_start_test.rb test/windows_command_start_test.rb
                   test/evidence_windows_check_test.rb test/update_check_path_test.rb].freeze
  EVIDENCE_RUN = %w[evidence run --repository shakacode/shaka --command test].freeze
  TEST = %w[-- test/executable_file_test.rb].freeze
  REVIEW_TESTS = %w[test/windows_local_review_test.rb test/windows_review_lookup_test.rb
                    test/doctor_windows_stop_test.rb test/windows_check_pipes_test.rb].freeze
  # Not bash.exe: System32 ships one as the WSL launcher.
  UNIX_TOOL_NAMES = %w[sh.exe env.exe dirname.exe].freeze
  UNIX_TOOLS = %r{msys64|[\\/]Git[\\/](?:usr[\\/]bin|bin|mingw64[\\/]bin)[\\/]?\z}i

  def call
    # One record per file, so a failing file does not hide the others' counts.
    (START_TESTS + REVIEW_TESTS).each { |file| record("start test #{File.basename(file)}") { start_test(file) } }
    record('evidence run starts a repository command') { evidence_run }
    record('review run reads the change and looks for the reviewer') { review_run }
    INSTALLS.each { |name, scenario| record(name) { install { |home, branch| send(scenario, home, branch) } } }
    self
  end

  private

  # A missing file fails its record instead of passing with fewer tests.
  def start_test(file)
    raise "missing test file: #{file}" unless File.file?(File.join(root, file))

    ruby_tests(file)
  end

  def evidence_run
    head = git_output('rev-parse', 'HEAD')
    output, error, success = capture([scoped_native_path, *helper, *EVIDENCE_RUN, '--root', root, '--ref', head, *TEST],
                                     600)
    puts "  helper #{success ? 'succeeded' : 'failed'}: #{success ? excerpt(error) : error_excerpt(error)}"
    return if success && completed?(output)

    detail = output.to_s.strip.empty? ? error_excerpt(error) : excerpt(output)
    raise "evidence run did not complete the test command: #{detail}"
  end

  # No reviewer CLI is installed here, so a run that read the change through Git ends at the lookup.
  def review_run
    head = git_output('rev-parse', 'HEAD')
    output, error, = capture([scoped_native_path, *helper, 'review', 'run', '--root', root, '--head', head,
                              '--base', head, '--reviewer', 'claude', '--timeout-seconds', '60'], 300)
    result = review_result(output, error)
    puts "  #{result['failure_stage']}: #{result['reason']}"
    return if result['failure_stage'] == 'executable_missing'

    raise "review run stopped before the reviewer lookup: #{error_excerpt(error)}"
  end

  def review_result(output, error)
    result = parse_json(output)
    return result if result.is_a?(Hash)

    stderr = error_excerpt(error)
    stdout = excerpt(output)
    puts "  helper stderr: #{stderr}" unless stderr.empty?
    parts = [stderr.empty? ? nil : "stderr=#{stderr}", stdout.empty? ? nil : "stdout=#{stdout}"].compact
    raise "review run returned no JSON: #{parts.join('; ')}"
  end

  # The result JSON follows the command output on standard output.
  def completed?(output)
    result = parse_json(output)
    return false unless result.is_a?(Hash)

    puts "  status #{result['status']} exit_code #{result['exit_code']}"
    result['status'] == 'completed' && result['exit_code'].to_i.zero?
  end

  # The start tests run with the Unix-filtered runner PATH, so they also prove the native start.
  def test_env = super.merge(native_path)

  # A native shell finds git through Git\cmd and nothing from Git's Unix tree.
  # Refuses a filtered PATH that still reaches a Unix tool, which would undo the native premise.
  def native_path
    entries = filtered_native_entries
    puts "  PATH keeps #{entries.size} entries without Unix tools"
    { 'PATH' => entries.join(File::PATH_SEPARATOR) }
  end

  # Scanning all hosted-runner tool directories in LocalReviewPathGuard.safe_path has
  # intermittently crashed Ruby 3.4.6 on Windows (see test/windows_local_review_test.rb).
  # Keep only the native directories evidence run and review run need.
  def scoped_native_path
    entries = filtered_native_entries
    scoped = [git_directory(entries), File.dirname(RbConfig.ruby), *windows_system_directories].reject(&:empty?).uniq
    reject_unix_tools!(scoped)
    puts "  PATH keeps #{scoped.size} scoped entries without Unix tools"
    { 'PATH' => scoped.join(File::PATH_SEPARATOR) }
  end

  def filtered_native_entries
    entries = path_environment.fetch('PATH', '').split(File::PATH_SEPARATOR).grep_v(UNIX_TOOLS)
    reject_unix_tools!(entries)
    entries
  end

  def reject_unix_tools!(entries)
    tools = entries.product(UNIX_TOOL_NAMES).map { |entry, tool| File.join(entry, tool) }.select { File.file?(it) }
    raise "filtered PATH still reaches #{tools.join(', ')}" unless tools.empty?
  end

  def git_directory(entries)
    name = windows? ? 'git.exe' : 'git'
    entries.find do |dir|
      path = File.join(dir, name)
      File.file?(path) && File.executable?(path)
    end || raise("filtered PATH has no executable #{name}")
  end

  def windows_system_directories
    return [] unless windows?

    system_root = path_environment.fetch('SystemRoot')
    [File.join(system_root, 'System32'), system_root]
  end

  def path_environment = ENV

  def helper
    scripts = File.join(root, 'skills/shaka/scripts')
    [RbConfig.ruby, '--disable-gems', '--disable-rubyopt', '-r', File.join(scripts, '../lib/shaka/ruby_requirement.rb'),
     File.join(scripts, 'shaka.rb')]
  end

  # An inherited GIT_DIR or similar would point git at another repository, as Source#git_raw notes.
  def git_environment = ENV.keys.grep(/\AGIT_/).to_h { |key| [key, nil] }

  def git_output(*arguments)
    output, status = Open3.capture2(git_environment, 'git', '-C', root, *arguments)
    raise "git #{arguments.first} failed" unless status.success?

    output.strip
  end
end
