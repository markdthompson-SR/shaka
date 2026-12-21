# frozen_string_literal: true

require 'minitest/autorun'
require 'tmpdir'
require 'open3'
require 'fileutils'
require 'rbconfig'
require 'yaml'
require_relative '../skills/shaka/lib/shaka/executable_file'

# The helpers and fakes the tests spawn need only Ruby's standard library. Under bundle exec
# RUBYOPT and BUNDLER_SETUP make each one load Bundler, several times its own startup.
# BUNDLE_* settings stay, so a test's own bundle exec still finds the bundle.
if defined?(Bundler)
  %w[RUBYOPT RUBYLIB].each { |key| ENV[key] = Bundler.original_env[key] }
  ENV.delete('BUNDLER_SETUP')
end
# Helper calls the tests spawn stay out of the developer's own call log.
ENV['SHAKA_CALL_LOG'] = 'off'
# A runner a test spawns must not report its fixtures' failures into the validation run's own phase log.
ENV.delete('SHAKA_PHASE_LOG')
ENV.delete('SHAKA_MANAGED_PHASE_LOG')
# This checkout is not the developer's linked installation, so every spawned call would say so.
ENV['SHAKA_NOTICES'] = 'off'
# A suite run from an Antigravity chat would add that host to every fixture's own, making each ambiguous.
ENV.delete('ANTIGRAVITY_CONVERSATION_ID')
# The suite's standalone fixtures also need to run independently of the orchestration host.
%w[T3CODE_THREAD_ID T3CODE_DESKTOP_HOST_SCOPE T3CODE_CLI_PATH T3_ACP_MCP_ENDPOINT].each do |key|
  ENV.delete(key)
end
# Background maintenance outlives a fixture repository and races Dir.mktmpdir's cleanup.
# Trial preparation refuses an inherited GIT_CONFIG_PARAMETERS, so a generated global config
# carries the setting after including the files Git would have read, in Git's own order.
module TestGitConfig
  module_function

  # Git expands ~ when it reads the include, so a test that changes HOME still gets that home's files.
  def own_files(env)
    return [env['GIT_CONFIG_GLOBAL']] if env['GIT_CONFIG_GLOBAL']

    xdg = env['XDG_CONFIG_HOME'] ? File.join(env['XDG_CONFIG_HOME'], 'git/config') : '~/.config/git/config'
    [xdg, '~/.gitconfig']
  end

  # Unquoted, Git would end the path at # or ;.
  def quoted(path) = %("#{path.gsub(/[\\"]/) { "\\#{it}" }}")

  def text(env)
    includes = own_files(env).map { |file| "[include]\n\tpath = #{quoted(file)}\n" }.join
    "#{includes}[maintenance]\n\tauto = false\n[gc]\n\tauto = 0\n"
  end
end

TEST_GIT_CONFIG_DIR = Dir.mktmpdir('shaka-test-gitconfig')
Minitest.after_run { FileUtils.remove_entry(TEST_GIT_CONFIG_DIR, true) }
ENV['GIT_CONFIG_GLOBAL'] = File.join(TEST_GIT_CONFIG_DIR, 'config').tap do |path|
  File.write(path, TestGitConfig.text(ENV))
end

WINDOWS = RUBY_PLATFORM.match?(/mswin|mingw/)

# The argv that starts a Shaka helper launcher, the same one the product uses; on Windows
# that is the launcher's exec line. Elsewhere tests run the launcher itself, and
# test/ruby_launcher_test.rb covers what it adds.
def shaka_command(launcher = File.expand_path('../skills/shaka/scripts/shaka', __dir__), windows: WINDOWS)
  Shaka::ExecutableFile.helper_command(launcher, windows:).freeze
end
SHAKA_COMMAND = shaka_command

# `description` reads the calling session. A canned Owner must not be judged against whichever
# chat happens to run the suite, so these spawns clear that session. Nil deletes the variable.
SESSION_ENV_CLEARED = %w[CODEX_THREAD_ID CLAUDE_CODE_SESSION_ID CLAUDE_CODE_HOST_SESSION_ID
                         CURSOR_CONVERSATION_ID OPENCODE_SESSION_ID PI_CODING_AGENT
                         SHAKA_MACHINE_ALIAS].to_h { |key| [key, nil] }.freeze

git_names = WINDOWS ? %w[git.exe git] : %w[git]
candidates = ENV.fetch('PATH').split(File::PATH_SEPARATOR).product(git_names)
candidates.map! { |dir, name| File.join(dir, name) }
TEST_GIT = candidates.find { |path| File.file?(path) && File.executable?(path) }
raise 'git executable not found' unless TEST_GIT

$LOAD_PATH.unshift File.expand_path('../skills/shaka/lib', __dir__)
require 'shaka/configuration/private_git_paths'
require 'shaka/usage/usage_records'

# Fixture Git commands must not inherit repository location or config overrides from the caller
# (for example, a Git hook's GIT_INDEX_FILE). GIT_CONFIG_GLOBAL stays set above.
GIT_ENV_CLEARED = Shaka::Configuration::PrivateGitPaths::GIT_ENVIRONMENT

# The identity every usage record carries; tests add the columns they render.
USAGE_RECORD = { 'host' => 'claude-code', 'sources' => ['s1'], 'responses' => ['c1'],
                 'contribution' => 'implementation', 'commits' => ['a' * 40], 'complete' => true,
                 'from' => '2026-09-14T12:00:00Z', 'to' => '2026-09-14T13:00:00Z' }.freeze

# What every description states about its purpose and proof; tests replace a field to exercise it.
INTENT = { 'why' => 'Review comments showed rebased commits as plain text.',
           'scope' => 'Commit links in local review comments.',
           'leaves_out' => 'The closing attestation line.',
           'safe_because' => 'A copy must make the identical change.' }.freeze
VERIFICATION = { 'checks' => ['Ran `bin/validate`: all tests passed.'],
                 'not_verified' => 'Nothing.' }.freeze
# The checkpoint reviewer's judgment of whether that proof covers the intent.
ADEQUACY = { 'verdict' => 'adequate', 'weakest_claim' => 'Rebased commits link to the right revision.',
             'next_check' => 'Publish one review comment on a rebased branch.' }.freeze
RISK = { 'rating' => 'low', 'reasons' => ['Only the checkpoint wording changes.'] }.freeze
# The description content a checkpoint runs on, with the two facts only the checkpoint reads.
CHECKPOINT_CONTENT = { 'summary' => 'Restore the missing-check error before submission.', 'intent' => INTENT,
                       'verification' => VERIFICATION,
                       'checkpoint' => { 'head' => 'a' * 40, 'audience' => 'Maintainers',
                                         'repair_history' => 'No repairs' } }.freeze

module MetricAssert
  def assert_metric(haystack, label, *values)
    row = "| #{label} | #{values.join(' | ')} |"
    assert_match(/(?:^|\n)#{Regexp.escape(row)}(?:\n|\z)/, haystack)
  end
end

# Descriptions accept only usage `shaka usage` marked, so fixtures wrap their tables the same way.
module RenderedUsage
  FIELDS = { 'host' => 'codex', 'sources' => ['s1'], 'responses' => ['r1'], 'contribution' => 'implementation',
             'commits' => ['a' * 40], 'complete' => true,
             'from' => '2026-09-14T12:00:00Z', 'to' => '2026-09-14T13:00:00Z' }.freeze

  module_function

  def body(table) = "#{Shaka::UsageRecords.begin_mark(FIELDS)}\n#{table}\n#{Shaka::UsageRecords::END_MARK}"
end

# Report identity digests are hexadecimal, so they can contain any refuted number by chance.
module UsageIdentityText
  def without_usage_identity(report) = report.sub(/\A<!-- shaka:usage .*\n/, '')
end

module BooleanAssert
  def assert_true(value, message = nil)
    assert_instance_of(TrueClass, value, message)
  end

  def assert_false(value, message = nil)
    assert_instance_of(FalseClass, value, message)
  end
end

module Minitest
  class Test
    include MetricAssert
    include UsageIdentityText
    include BooleanAssert
  end
end

# Writes ~/.agents/shaka/config.yml under HOME with these wip choices and returns its path.
def write_personal_wip(home, wip)
  path = File.join(home, '.agents/shaka/config.yml')
  FileUtils.mkdir_p(File.dirname(path))
  File.write(path, YAML.dump('version' => 1, 'wip' => wip))
  path
end

# The argv that starts the extensionless sh or Ruby SCRIPT. Windows ignores its shebang, so there
# Git for Windows' sh execs it, found and started as evidence run starts a repository command;
# elsewhere it is SCRIPT.
def script_command(script)
  Shaka::ExecutableFile.script_command(script, shell: lambda {
    require 'shaka/evidence/timed_check'
    Shaka::Evidence::TimedCheck.git_shell(Dir.tmpdir)
  })
end
