# frozen_string_literal: true

module Shaka
  # First-run help needs neither a repository nor a GitHub connection.
  module Welcome
    TEXT = <<~TEXT
      Give your coding agent a task. Review the intent and the evidence, not every line.

      In Codex, use $shaka; in Claude Code, Cursor, or OpenCode, use /shaka.
      In Pi, load the installed Shaka skill and give it the same request.

      Start small:
        $shaka Fix search when the query contains an apostrophe
      Set up a project:
        $shaka Configure this repository for Shaka. Keep merge policy ask
      Resume a PR:
        $shaka https://github.com/OWNER/REPO/pull/123
      Check your setup:
        $shaka doctor
      Explore topics:
        $shaka help

      The agent waits for your reply when your model or effort is unknown or differs from its recommendation.
      End a task with Go, naming no model or effort, to keep your settings and start right away.

      Add one of these after the program. If it already ends in a command, replace that command:
        help                 Browse topics, example prompts, and guides.
        doctor               Check this machine and repository; get setup advice.
        doctor --root DIR    Check another checkout.
        --help               List commands. Read a command's guide before using a flag.

      Doctor lists supported reviewer CLIs and their installation guidance.
      A second provider can give independent review; extra CLIs are optional.
      Ask keeps the final merge with you. Auto merges after required checks and review.

      Start here: https://github.com/shakacode/shaka/blob/main/docs/getting-started.md
    TEXT

    def self.run
      puts TEXT
      0
    end
  end
end
