# Developing Shaka

Read [AGENTS.md](https://github.com/shakacode/shaka/blob/main/AGENTS.md) before changing the project. Runtime code uses Ruby's
standard library and `gh`; development adds test, lint, and documentation parsers through Bundler.
Install Node.js 22.19 or newer for the Pi extension tests. No npm installation is needed.
The documentation parsers use prebuilt gems on the platforms in `Gemfile.lock`.
When a prebuilt gem is unavailable, installing the development bundle requires
Rust for Commonmarker and a C compiler for Nokogiri.

```bash
.agents/shaka/bin/setup
bundle exec lefthook install
.agents/shaka/bin/test test/repository_config_test.rb
.agents/shaka/bin/validate
```

`setup` installs dependencies for working on Shaka. `bin/install` instead links
Shaka skills into a coding agent's skills directory. `test` accepts test paths;
`validate` chooses appropriate checks. `bin/validate` runs all tests and lint.

`lefthook install` adds Git hooks, once per clone, that check only the files you
change. A commit with a Ruby syntax error, or a RuboCop offence RuboCop cannot
fix, is rejected in seconds, and a push lints the Ruby files its commits
changed. The commit hook also fixes what RuboCop can, adds missing final
newlines, and runs the docs link check when documentation or skills change.
`validate` warns while the hooks are missing. `--no-verify` skips them once.

## Where changes belong

| Location | Purpose |
| --- | --- |
| `docs/` | Product guides and settings |
| `skills/shaka/config/workflow.yml` | Ordered agent instructions |
| `skills/shaka/config/enforcement.yml` | Which rules code or the agent enforces |
| `skills/shaka/references/` | Procedures loaded by skills when needed |
| `skills/shaka/lib/shaka/` | Ruby implementation |
| `contributing/` | Development, packaging, and release guidance |
| `internal/` | Public plans, trials, and temporary migration records |

Run `shaka workflow` and `shaka enforcement` after changing the workflow. Check
relative links and packaged references when moving documentation. A passing
link check does not establish usability; use a representative reader task for
a substantial rewrite. See [configuration internals](configuration-internals.md)
for parser and policy boundaries.

## Previewing an older branch in T3 Code

If an older [PR preview](../internal/rendering-preview.md) rejects the host
`T3 Code` or requires a provider link, update the branch with T3 support from
the default branch before retrying. Keep the host `T3 Code` and **Chat link**
set to `UNKNOWN`. The provider link can open a different conversation.

## Editing skill instructions

Apply the `writing-for-agents` skill (source: Matt Pocock's
[Writing for agents](https://github.com/mattpocock/skills/blob/321658273cb1d20b76026717d027d505790106d4/skills/productivity/writing-for-agents/SKILL.md),
which opens directly without installing skills) before editing agent-facing
text, then follow these steps. They work from a fresh checkout with any editor.

1. **Check when the agent reads the instruction.** Name the task or condition
   that triggers it. Keep steps every run needs in the main procedure. Link
   to a reference at the point where its condition applies. Keep each rule
   in one maintained place.
2. **Write for the agent taking the next step.** Put the condition before the
   action. Say who acts and use the exact command, flag, or field name. Keep
   warnings that explain a plausible mistake. Cut repeated instructions and
   phrases that add no meaning.
3. **Compare the revision with the original on the same task.** For each
   instruction you remove or shorten, name what still makes the agent do it,
   confirm the change intentionally drops it, or restore it. Check that the
   agent still knows who acts, what triggers the step, what is required, and
   when to stop or ask for approval. Preserve authority boundaries and failure
   handling. For example, a walkthrough of a merged PR uses the comparison
   recorded for that PR even if the default branch has moved. For a
   substantial rewrite, try a representative task from the normal entry point.
   Require the trial to quote the instruction behind each action or say
   `not instructed`, and report which decisions it exercised.

For a prose pass, read pstack's
[Technical writing](https://github.com/cursor/plugins/blob/main/pstack/skills/technical-writing/SKILL.md)
and [Unslop](https://github.com/cursor/plugins/blob/main/pstack/skills/unslop/SKILL.md).
The links open the source files without installing skills.
For PR descriptions and checkpoint reports, use
[Shaka's writing guide](../skills/shaka/references/writing.md).
