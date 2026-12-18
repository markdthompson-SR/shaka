# frozen_string_literal: true

require_relative 'install_scenario_support'
require_relative 'support/in_process_installer'

# The install matrices run in-process, so these cases hold that to what a real `bin/install` process does.
class InProcessInstallerTest < Minitest::Test
  include InstallScenarioSupport
  include InProcessInstaller

  LIBRARY = File.expand_path('../skills/shaka/lib', __dir__)

  def test_output_and_exit_status_match_the_real_process
    root = default_install
    second = clone_to(File.join(@directory, 'second clone'))
    assert_same_run(0, root, '--status', '--json')
    assert_same_run(0, root, '--repair')
    assert_same_run(0, root, '--help')
    assert_same_run(1, root, '--repair', '--update')
    assert_same_run(1, second, '--directory', second, '--repository', @remote)
  end

  def test_the_process_state_is_restored
    before = [ENV.to_h, $stdout, $stderr]
    bin_install(@root, '--status', env: { 'SHAKA_TEST_ONLY' => 'set' })
    assert_equal before, [ENV.to_h, $stdout, $stderr]
    assert_raises(RuntimeError) { with_process_state({ 'HOME' => @home }, StringIO.new) { raise 'stop' } }
    assert_equal before, [ENV.to_h, $stdout, $stderr]
  end

  private

  # A refusal may name a file beside the running library, which is the fixture's copy only in the real process.
  def assert_same_run(exitstatus, root, *)
    output, process = spawn_bin_install(root, *)
    copy = Shellwords.escape(File.join(File.realpath(root), 'skills/shaka/lib'))
    expected = [exitstatus, output.gsub(copy) { Shellwords.escape(LIBRARY) }]
    assert_equal exitstatus, process.exitstatus, output
    in_process, result = bin_install(root, *)
    assert_equal expected, [result.exitstatus, in_process]
  end
end
