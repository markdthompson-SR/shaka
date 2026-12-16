// A test stand-in for a Windows command such as gh.exe. Shaka accepts only NAME.exe on Windows,
// so FakeCommand copies this launcher beside the extensionless Ruby fake NAME. It runs that fake
// with the test run's Ruby and returns the fake's exit status.
//
// Ruby on Windows expands * and ? in its command-line arguments, even quoted ones, so the
// arguments travel in SHAKA_FAKE_ARGS instead: each one base64-encoded UTF-8 followed by a
// comma. The prelude FakeCommand writes into every fake restores ARGV from it.
using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Text;

class FakeCommand
{
    // FakeCommand replaces this with the test run's Ruby before it compiles the launcher.
    const string Ruby = @"RUBY_EXECUTABLE";

    static int Main(string[] args)
    {
        string launcher = Assembly.GetEntryAssembly().Location;
        string script = Path.Combine(Path.GetDirectoryName(launcher), Path.GetFileNameWithoutExtension(launcher));
        StringBuilder encoded = new StringBuilder();
        foreach (string arg in args) encoded.Append(Convert.ToBase64String(Encoding.UTF8.GetBytes(arg))).Append(',');

        ProcessStartInfo start = new ProcessStartInfo(Ruby, "\"" + script + "\"");
        start.UseShellExecute = false;
        start.EnvironmentVariables["SHAKA_FAKE_ARGS"] = encoded.ToString();
        using (Process child = Process.Start(start))
        {
            child.WaitForExit();
            return child.ExitCode;
        }
    }
}
