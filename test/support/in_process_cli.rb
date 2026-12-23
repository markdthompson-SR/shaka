# frozen_string_literal: true

require 'open3'
require 'stringio'
require_relative '../../skills/shaka/lib/shaka/call_log'
require_relative '../../skills/shaka/lib/shaka/configuration/git_memo'

# Runs skills/shaka/scripts/shaka.rb inside the test worker process and evaluates Ruby fake `gh`
# scripts in-process, avoiding a Ruby boot for `shaka` plus 10-20 Ruby boots for fake `gh` per test.
# Matches test/support/in_process_installer.rb: safe within single-threaded Minitest worker processes.
module InProcessCli
  SHAKA_SCRIPT = File.expand_path('../../skills/shaka/scripts/shaka.rb', __dir__)

  # Matches Process::Status#success? and #exitstatus for callers of Open3.capture3.
  Result = Data.define(:exitstatus) do
    def success? = exitstatus.zero?
  end

  # Intercepts Open3.capture3 calls to Ruby fake `gh` executables and evaluates them in-process.
  module FakeGh
    Call = Data.define(:path, :source, :args, :env, :stdin_data, :chdir)
    UNSAFE_FOR_IN_PROCESS = /\b(?:STDOUT|STDERR|exec|system)\b/

    module_function

    def intercept(&)
      original = Open3.method(:capture3)
      Open3.define_singleton_method(:capture3) do |*args, **kwargs|
        call = FakeGh.build_call(args, kwargs)
        call ? FakeGh.run_call(call) : original.call(*args, **kwargs)
      end
      yield
    ensure
      Open3.define_singleton_method(:capture3, original)
    end

    def build_call(args, kwargs)
      return nil if Gem.win_platform?

      extra_env, cmd_args = args.first.is_a?(Hash) ? [args.first, args.drop(1)] : [{}, args]
      path = resolve_path(cmd_args.first, extra_env['PATH'])
      source = ruby_source(path)
      return nil unless source

      Call.new(path:, source:, args: cmd_args.drop(1), env: extra_env,
               stdin_data: kwargs[:stdin_data].to_s, chdir: kwargs[:chdir])
    end

    def resolve_path(program, override_path)
      return nil unless program.is_a?(String) && File.basename(program) == 'gh'
      return (File.file?(program) && File.executable?(program) ? program : nil) if program.include?(File::SEPARATOR)

      find_executable(program, override_path)
    end

    def find_executable(program, override_path)
      dirs = (override_path || ENV.fetch('PATH', '')).split(File::PATH_SEPARATOR)
      dirs.map { |dir| File.join(dir, program) }.find { |file| File.file?(file) && File.executable?(file) }
    end

    def ruby_source(path)
      return nil unless path && File.file?(path)

      source = File.read(path, encoding: 'UTF-8')
      return nil unless source.start_with?('#!') && source.lines.first.to_s.include?('ruby')
      return nil if source.match?(UNSAFE_FOR_IN_PROCESS)

      source
    end

    def run_call(call)
      out = StringIO.new
      err = StringIO.new
      status = InProcessCli.with_io_state(call.args, call.env, stdin: StringIO.new(call.stdin_data), out:, err:) do
        evaluate_call(call)
      end
      [out.string, err.string, Result.new(exitstatus: status)]
    end

    def evaluate_call(call)
      return evaluate(call.source, call.path) unless call.chdir

      Dir.chdir(call.chdir) { evaluate(call.source, call.path) }
    end

    def evaluate(source, path)
      mod = Module.new
      mod.const_set(:STDIN, $stdin)
      mod.module_eval(source, path, 1)
      0
    rescue SystemExit => e
      e.status
    end
  end

  module_function

  def run(*arguments, env: {})
    return spawn_cli(arguments, env) if call_log_enabled?(env)

    out = StringIO.new
    err = StringIO.new
    status = with_io_state(arguments, env, stdin: StringIO.new, out:, err:) { FakeGh.intercept { invoke_script } }
    [out.string, err.string, Result.new(exitstatus: status)]
  end

  def call_log_enabled?(env)
    effective = env.key?('SHAKA_CALL_LOG') ? env['SHAKA_CALL_LOG'] : ENV.fetch('SHAKA_CALL_LOG', nil)
    effective != 'off'
  end

  def spawn_cli(arguments, env)
    Open3.capture3(env, *SHAKA_COMMAND, *arguments.map(&:to_s))
  end

  def invoke_script
    saved = save_process_caches
    load(SHAKA_SCRIPT, true)
    0
  rescue SystemExit => e
    e.status
  ensure
    restore_process_caches(saved)
  end

  def save_process_caches
    memo = Shaka::Configuration::GitMemo.instance_variable_get(:@entries)
    tags = Shaka::CallLog.instance_variable_get(:@tags)&.dup
    extras = Shaka::CallLog.instance_variable_get(:@extras)&.dup
    Shaka::Configuration::GitMemo.enable
    Shaka::CallLog.instance_variable_set(:@tags, {})
    Shaka::CallLog.instance_variable_set(:@extras, {})
    [memo, tags, extras]
  end

  def restore_process_caches(saved)
    Shaka::Configuration::GitMemo.instance_variable_set(:@entries, saved[0])
    Shaka::CallLog.instance_variable_set(:@tags, saved[1])
    Shaka::CallLog.instance_variable_set(:@extras, saved[2])
  end

  def with_io_state(arguments, env, out:, err:, stdin: $stdin)
    saved = [ARGV.dup, ENV.to_h, $stdin, $stdout, $stderr]
    ARGV.replace(arguments.map(&:to_s))
    env.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value.to_s }
    $stdin = stdin
    $stdout = out
    $stderr = err
    yield
  ensure
    restore_io_state(saved)
  end

  def restore_io_state(saved)
    ARGV.replace(saved[0])
    ENV.replace(saved[1])
    $stdin = saved[2]
    $stdout = saved[3]
    $stderr = saved[4]
  end
end
