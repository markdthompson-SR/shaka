# frozen_string_literal: true

require 'stringio'
require_relative '../../skills/shaka/lib/shaka/install/command'

# Runs the command `bin/install` dispatches to inside the test process, which saves a Ruby startup on
# every launch. Include it after InstallScenarioSupport. Git, `sh -c` next steps, and the installed helper
# still run as children. It runs this checkout's library instead of the fixture's copy, so a test about
# the copy, or about `bin/install` itself, calls spawn_bin_install.
module InProcessInstaller
  # Answers what callers ask of a Process::Status.
  Result = Data.define(:exitstatus) do
    def success? = exitstatus.zero?
  end

  private

  def bin_install(root, *arguments, env: {})
    output = StringIO.new
    status = with_process_state(environment.merge(env), output) do
      Shaka::Install::Command.new(File.expand_path(root)).run(arguments)
    rescue SystemExit => e # --help exits, which would otherwise end the whole test run.
      e.status
    end
    [output.string, Result.new(exitstatus: status)]
  end

  # ENV itself changes, because the installer reads HOME through Dir.home and its children inherit the rest.
  def with_process_state(env, output)
    saved = [ENV.to_h, $stdout, $stderr]
    ENV.update(env)
    $stdout = $stderr = output
    yield
  ensure
    ENV.replace(saved[0])
    $stdout, $stderr = saved.drop(1)
  end
end
