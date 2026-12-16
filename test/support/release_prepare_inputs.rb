# frozen_string_literal: true

require 'json'
require 'open3'
require 'shellwords'
require_relative '../release_preflight_helpers'
require_relative 'release_behavior_fixture'

# Inputs for the release prepare tests: behavior batches and a validation helper.
module ReleasePrepareInputs
  COMPARISON_CHOICES = %w[--comparison --skip-candidate-comparison].freeze
  def write_behavior_records
    _commit, records = ReleaseBehaviorFixture::Records.passing(File.join(@root, 'skills/shaka'))
    path = File.join(@directory, 'release-records.json')
    File.write(path, JSON.generate(records))
    path
  end

  # Answers `evidence run` with the fixture's result and passes every other call to the real helper.
  def fake_helper
    path = File.join(@directory, 'helper')
    File.write(path, <<~RUBY)
      #!#{RbConfig.ruby}
      exec(#{File.join(ReleasePreflightHelpers::ROOT, 'skills/shaka/scripts/shaka').inspect}, *ARGV) unless ARGV.first(2) == %w[evidence run]
      print File.read(#{@validation.inspect})
    RUBY
    File.chmod(0o755, path)
    path
  end

  # The printed next step survives a path with spaces when pasted into a shell.
  def assert_publish_hint(approval)
    assert_equal ['bin/release', 'publish', '--approval', approval], Shellwords.split(@output.lines.last)
  end

  RELEASE = File.join(ReleasePreflightHelpers::ROOT, 'bin/release')

  private

  # Runs prepare with --skip-candidate-comparison unless the arguments choose a comparison input.
  def run_prepare(*arguments)
    # Each run needs a new output directory unless the test chose one.
    @used_out = @out || File.join(@directory, "release out #{@runs = @runs.to_i + 1}")
    arguments = ['--shaka', fake_helper, *arguments] unless arguments.include?('--shaka')
    arguments << '--skip-candidate-comparison' unless arguments.intersect?(COMPARISON_CHOICES) || @no_comparison_choice
    Open3.capture3(RbConfig.ruby, RELEASE, 'prepare', '--out', @used_out, *arguments, chdir: @root)
  end

  def prepare(*)
    output, error, status = run_prepare(*)
    assert_predicate status, :success?, error
    @output = output
    JSON.parse(output[/\A\{.*?^\}/m])
  end

  def assert_refused_prepare(message, *)
    _output, error, status = run_prepare(*)
    refute_predicate status, :success?
    assert_includes error, message
  end
end
