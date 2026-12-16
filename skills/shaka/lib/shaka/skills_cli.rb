# frozen_string_literal: true

module Shaka
  # A skill copied by the Skills CLI has no installer record. Its guide says when Skills CLI
  # commands are safe to run, so diagnostics link there instead of repeating a command.
  module SkillsCli
    GUIDE = 'https://github.com/shakacode/shaka/blob/main/docs/manual-installation.md#install-with-the-skills-cli'
  end
end
