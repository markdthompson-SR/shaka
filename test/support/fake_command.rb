# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# Fake commands that a spawned helper finds on PATH ahead of the real ones. On Windows, Shaka
# looks a command up only as NAME.exe and never starts an extensionless file or a .cmd shim, so
# there each fake also gets NAME.exe: the launcher in fake_command.cs, which runs the Ruby fake.
module FakeCommand
  SOURCE = File.expand_path('fake_command.cs', __dir__)
  # Restores the arguments the Windows launcher passed in SHAKA_FAKE_ARGS. Only Windows fakes get it, so
  # an inherited SHAKA_FAKE_ARGS cannot replace a fake's real arguments elsewhere.
  PRELUDE = "ARGV.replace(ENV.delete('SHAKA_FAKE_ARGS').split(',', -1)[0...-1].map { |arg| " \
            "arg.unpack1('m').force_encoding(Encoding::UTF_8) }) if ENV.key?('SHAKA_FAKE_ARGS')\n"

  module_function

  # INTERPRETER is the fake's shebang elsewhere; the Windows launcher always runs this test run's Ruby.
  def write(dir, name, source, interpreter: RbConfig.ruby)
    path = File.join(dir, name)
    File.binwrite(path, "#!#{interpreter}\n#{PRELUDE if windows?}#{source}")
    File.chmod(0o755, path)
    FileUtils.cp(launcher, "#{path}.exe") if windows?
    path
  end

  # PATH with DIRS ahead of the current entries.
  def path(*dirs) = [*dirs, ENV.fetch('PATH')].join(File::PATH_SEPARATOR)

  def windows? = RUBY_PLATFORM.match?(/mswin|mingw/)

  # Compiled once per test process into a directory only this process uses, so no launcher
  # left by another run or user is ever copied into a fixture. The launcher runs this Ruby.
  def launcher
    @launcher ||= begin
      directory = Dir.mktmpdir('shaka-fake-command')
      at_exit { FileUtils.rm_rf(directory) }
      source = File.join(directory, 'fake_command.cs')
      File.write(source, launcher_source(RbConfig.ruby))
      compile(source, File.join(directory, 'fake-command.exe'))
    end
  end

  # The launcher source with RUBY in its verbatim string. The block keeps sub from reading a
  # backslash and digit in a path such as Ruby\3.4.6 as a capture reference.
  def launcher_source(ruby) = File.read(SOURCE).sub('RUBY_EXECUTABLE') { windows_path(ruby).gsub('"', '""') }

  def compile(source, destination)
    # csc reads a / inside a path as the start of an option, so it gets backslashes.
    output, status = Open3.capture2e(compiler, '/nologo', '/target:exe', "/out:#{windows_path(destination)}",
                                     windows_path(source))
    raise "Could not compile the fake command launcher:\n#{output}" unless status.success?

    destination
  end

  def windows_path(path) = path.tr('/', '\\')

  # The C# compiler that ships with .NET Framework 4 on every supported Windows.
  def compiler
    windows = ENV.fetch('WINDIR', 'C:/Windows').tr('\\', '/')
    found = Dir.glob(File.join(windows, 'Microsoft.NET/Framework*/v4*/csc.exe')).max
    found || raise('The fake command launcher needs csc.exe from .NET Framework 4, which was not found.')
  end
end
