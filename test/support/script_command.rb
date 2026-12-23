# frozen_string_literal: true

require_relative '../../skills/shaka/lib/shaka/executable_file'
require 'tmpdir'

# The argv that starts the extensionless sh or Ruby SCRIPT. Windows ignores its shebang, so there
# Git for Windows' sh execs it, found and started as evidence run starts a repository command;
# elsewhere it is SCRIPT.
def script_command(script)
  Shaka::ExecutableFile.script_command(script, shell: lambda {
    require 'shaka/evidence/timed_check'
    Shaka::Evidence::TimedCheck.git_shell(Dir.tmpdir)
  })
end
