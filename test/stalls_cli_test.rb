# frozen_string_literal: true

require_relative 'test_helper'
require 'open3'
require 'shaka/stalls/command'

# The helper dispatches `stalls` and checks its flags before reading GitHub.
class StallsCliTest < Minitest::Test
  def test_the_command_refuses_a_bad_threshold
    _, err = capture_io { assert_equal 1, Shaka::Stalls::Command.run(%w[owner/repo --quiet-hours 0]) }

    assert_includes err, 'positive'
  end

  def test_the_helper_dispatches_stalls
    output, status = Open3.capture2e(*SHAKA_COMMAND, 'stalls', '--help', chdir: File.expand_path('..', __dir__))

    assert_predicate status, :success?, output
    assert_includes output, 'Usage: shaka stalls OWNER/REPO'
  end
end
