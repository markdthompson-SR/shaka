# frozen_string_literal: true

require_relative 'official_install_support'
require 'shaka/install/session_hook'

# What the Antigravity installation tests share: where the installer links the skill and writes its hook.
module AntigravityInstallSupport
  include OfficialInstallSupport

  private

  def skill_link = File.join(@home, '.agents/skills/shaka')
  def hooks_path = File.join(@home, '.gemini/config/hooks.json')
  def hooks = JSON.parse(File.read(hooks_path))

  def helper_command = "#{File.join(@home, '.agents/skills/shaka/scripts/shaka')} update-check --session-start"

  def shaka_commands
    (hooks.dig('shaka-update-check', 'SessionStart') || []).select { Shaka::Install::SessionHook.owned?(it) }
                                                           .map { it['command'] }
  end

  def install_antigravity(*extra)
    installed('--directory', @root, '--repository', @remote, '--agent', 'antigravity', *extra)
  end

  def installed(*) = invoke(*).tap { |output, status| assert_predicate status, :success?, output }.first
end
