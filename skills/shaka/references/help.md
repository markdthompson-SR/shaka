# Interactive help

Use this path when the invocation is `help`, `help <topic>`, or a general question about Shaka.
Skip it for bare `doctor`, active-settings `configure`, or live installation verification; explicit `help doctor` stays here.
Resolve the trusted installed helper as the skill directs before running it.

Do not run `workflow`. Do not run `doctor` unless asked. Do not edit files, commit, publish comments, or merge.
Stay in help mode until the user gives a task or asks for another route.

## Show topics or answer a question

- For `help` alone, run the saved helper's `help --json` command. You receive the topic groups and catalog prompts.
  Reply with the topic groups and a few copyable prompts for the user's host.
  Codex uses `$shaka`. Antigravity, Claude Code, Cursor, OpenCode, and GitHub Copilot use `/shaka`. Pi uses the loaded skill.
  Ask the user to name a topic or ask a question, then stop.
- For `help <topic>` or a specific question, run `help TOPIC`. If `help TOPIC` reports an unknown topic, or when matching a question to a topic, run `help --json` and choose the closest topic.
  When the output reports a `Local guide` path, or JSON fields `local_doc` and `anchor`, read that section from the installed Shaka checkout.
  Take the answer from that guide.
  When no local guide is packaged, answer from the `help` output and the installed references beside this file, and link the public guide URL.
- For a question about a Shaka CLI command's options, read that command's guide and any command-specific packaged help file in the installed skill (such as `../config/walkthrough-help.md` for `walkthrough --help`) and summarize the flags they document.
  Do not rely on the shared `COMMAND --help` parser flag list: some commands reject `--help` as an unknown operation, and the shared parser can list flags a command rejects.
- For a question about this repository's active settings, or about what a reviewer receives, switch to the [configure procedure](configure.md).
  When the user asks to run a live setup or environment diagnosis, switch to [guided start](guided-start.md) and run `doctor`.
  When they only ask how setup works or what a symptom means, answer from the setup guide and do not run `doctor`.

## Keep answers concrete

- Lead with what the user can do, and give one short prompt they can paste.
- Say what the helper checks and what the agent instructions say. Do not present a proposed feature as shipped.
- `tour` (with or without a pull request), or a request to walk through a pull request, is the walkthrough route in the skill.
  `help tour` stays here. Answer that topic and stop.
- Link the public guide when the reader needs it. End with one next step or question.
