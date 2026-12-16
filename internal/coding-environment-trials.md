# Coding-environment trials record

These are dated observations, not a current support matrix. On September 23, 2026,
the maintainer reported additional team use of Pi and OpenCode beyond these
recorded trials. The observations below retain their original dates and limits.
For installation, see [development environments](../docs/coding-agents.md).

## September 2026 trials

These observations were made on September 14, 15, and 17, 2026. A successful install or CLI
startup does not establish a complete workflow, and workflow success does not
establish complete usage attribution.

| Capability | Codex CLI 0.154.0 | Claude Code desktop 2.1.270, CLI 2.1.272 | Cursor CLI 2026.09.10-fd3934a | OpenCode 1.18.31 | Pi 0.85.1 |
| --- | --- | --- | --- | --- | --- |
| Installation and startup | Dedicated skill installation and explicit trusted-file startup checked. | A symlinked personal skill loaded in the desktop app and in `claude -p`; `/shaka` asked for the task and merge preference and stopped before edits. A same-named repository skill did not replace it. | Dedicated CLI package version/help checked; Cursor skill instruction activation unverified. | Canonical `~/.config/opencode/skills` install documented; TUI activation trial pending. | Shared Agent Skill loaded from a trusted external source; no Pi-specific copy or launcher. |
| OS write boundary | A native workspace sandbox denied writes to the separate trusted source, installed link, and link directory while allowing the session and target checkout. | No launcher or sandbox; the user's permission mode applies. Not separately probed. | Native Cursor sandbox boundary unverified. | No launcher sandbox; the user's permission mode applies. The launcher disables project-local discovery so the target's `.opencode` plugins, config and instructions never load. Not separately probed. | The user's Pi tool permissions apply; no separate boundary was probed. |
| Real workflow | Protected PR operations exercised with Shaka. A fresh CLI task implemented and verified the Astro website guides using its repository instructions; the owning task handled publication. | One consumer PR delivered end to end on September 17, 2026: agent-workflows-com#62, branch through TDD, seam validation, five review rounds, helper-published description and walkthrough, helper merge in Ask mode. | Consumer delivery unverified. | Consumer delivery unverified. | The Pi usage-reader implementation was the first recorded delivery trial; broader consumer evidence remained pending. |
| Usage | Reader matched 14 real CLI responses and repeated-source input without double counting; attribution remains partial. | Reader matched an independent per-response aggregate for a desktop session with a subagent and two models, and Claude Code's own totals for two CLI runs. | Stop-hook reader works against captured desktop `3.20.21` `grok-4.6` payloads, but has not produced records in a real delivery ([#111](https://github.com/shakacode/shaka/pull/111)); transcripts and bubble `tokenCount` remain unused. | Export reader matched an independent per-response aggregate for a real 49-response session (all counters, interval, version); the session must be named with `--session` and attribution remains partial. | Reader matched an independent aggregate of selected active-branch responses, including reasoning and native nominal cost; abandoned branches were excluded. Compaction, branch-summary, and tool-nested model usage remain excluded. |

The Codex write test establishes that particular local boundary. It does not
establish equivalent behavior in the desktop app, other versions, or other hosts.
Repeated consumer use, including failed checks, changed PR heads, and Ask/Auto
stopping behavior, is still required before claiming broader adoption.

## October 2026 feedback-resumption trial

These observations were made on October 4, 2026 for
[#419](https://github.com/shakacode/shaka/issues/419). They cover one Claude Code
desktop session and one Codex desktop session. They do not establish the same
behavior in other versions, hosts, or sessions. Times are UTC.

| Fact | Claude Code desktop 2.1.283 | Codex desktop, version UNKNOWN |
| --- | --- | --- |
| Shaka revision | `78fd6ebd336aec38751cce9bfb804cf869155225` | `0ea84cb3698dbcb06ddb72392c85be02f1c2c149` |
| Resumption mechanism tested | A command started with the `Bash` tool's `run_in_background` option. When it exits, the host starts a new turn in the owning chat. | A command session left running when the turn ended. |
| Probe result | Observed: a 45-second command started at 08:47:57, finished at 08:48:42, and a new turn began at 08:48:49 with no user message between. | Observed: the command finished at 07:00:34 and no turn followed until the user's next message. |
| Merge preference | Ask | Ask |

The probe isolates host resumption from GitHub detection. It does not show that
`pr watch --comments-only` resumes a chat after an Ask handoff.

### Live feedback cases

Each case is recorded as observed, simulated, or not yet run. A simulation is an
action the agent's own GitHub account performed in place of a maintainer.

| Case | Result |
| --- | --- |
| Ordinary comment resumes the chat | Not yet run |
| Review summary resumes the chat | Not yet run |
| Inline comment resumes the chat | Not yet run |
| Actionable feedback withdraws merge readiness | Not yet run |
| No duplicate reply after a monitor restart | Not yet run |
| Monitor expiry and renewal | Not yet run |
| Changed Owner value | Not yet run |
| Confirmed ownership transfer | Not yet run |
| PR closure | Not yet run |
| Unavailable resumption names a person and resume prompt | Not yet run |

## October 2026 Claude Code on the web trial

These observations were made on October 30, 2026, in one Claude Code cloud session
at Shaka revision `3a95ad8a7bf22cf8eb7a6cdcb7e355878f8479f3`. They back the
[Cloud sessions guide](../docs/cloud-sessions.md) and
do not establish the same behavior in other images, network policies, or CLI versions.

| Fact | Observed |
| --- | --- |
| Ruby | The image's `ruby` was 3.3.6. `rbenv install 3.4.6` built Ruby 3.4.6 in 3 minutes 35 seconds. |
| Installation | `bin/install --agent claude` with Ruby 3.4.6 linked `~/.claude/skills/shaka`; doctor then reported Install state A1. |
| Claude reviewer | The preinstalled `claude` CLI answered `claude -p` without sign-in. `shaka review run --reviewer anthropic/claude` completed. |
| Codex CLI | `npm install -g @openai/codex` installed 0.166.0. `codex exec` reached `api.openai.com/v1/responses`. |
| Codex credentials | With only `OPENAI_API_KEY` set, `codex exec` sent no key (`401 Missing bearer`). With `CODEX_API_KEY` set, it sent the key and OpenAI judged it (`401 invalid_api_key` for a fake key). |
| Codex sandbox | `codex sandbox` ran `git log` in the checkout and refused a write with `Read-only file system`. |
| GitHub | `gh api repos/shakacode/shaka` succeeded with push permission. Every GraphQL call returned `HTTP 403: GitHub GraphQL is not available from Claude Code sessions`, so `shaka pr` failed and doctor's Repository access check failed. |
| ChatGPT sign-in | `codex login --device-auth` printed `https://auth.openai.com/codex/device` and a one-time code that expires in 15 minutes. |
| Not tested | A real OpenAI key, completing the ChatGPT sign-in and reviewing on it, a limited network policy, and whether a saved review consent survives into a new session. [Issue 277](https://github.com/shakacode/shaka/issues/277#issuecomment-6541487155) tracks the pending checks. |

## November 2026 setup script trial

On November 15, 2026, at Shaka revision `04cd784f1eb5af10c7475c39235dfffbb57de509`,
an earlier version of the setup script in the [Claude Code on the web guide](../docs/cloud-sessions.md#claude-code-on-the-web)
was saved to a personal cloud environment with unrestricted network access.

| Fact | Observed |
| --- | --- |
| Same session | Each script step, run by hand, built Ruby 3.4.10 and linked `~/.claude/skills/shaka`; `update-check` reported `current`. |
| New session | A session started afterwards ran the script before Claude started; Ruby build and install took under 3 minutes. `~/.claude/skills/shaka` linked to the official clone, `update-check` reported `current`, doctor reported Ruby 3.4.10 healthy and failed only GitHub GraphQL, and `shaka` appeared in the session's skill list. |
| GitHub | `gh pr create --dry-run` and `shaka comments` both failed with the GraphQL 403. `git push` of a branch named by the default `branches.name` template (`justin808-claude/ad-hoc-cloud-setup-docs`) succeeded and kept its name. |

## November 2026 Antigravity 2.0 and `agy` CLI trial

These observations were made on November 29, 2026 UTC (November 28 local) for
[#1396](https://github.com/shakacode/shaka/issues/1396) at Shaka revision
`18bdbb762d3828439bf870130f7777e0d76a768c`. They cover one Antigravity desktop
`2.36.0` (`hub-2.36.0`) session running `gemini-4-neon-high` (effort `high`) and
one `agy` CLI `1.5.20` print-mode probe on macOS (`m5`, Ruby 3.4.6, Git 2.54.0,
`gh` 2.101.0). They do not establish the same behavior in other versions,
interactive `agy` CLI sessions, or restricted sandboxes.

| Capability | Observed |
| --- | --- |
| Installation and doctor | Task started via `/shaka https://github.com/shakacode/shaka/issues/1396` in Antigravity desktop `2.36.0`. `shaka install --verify` verified `~/.local/share/shaka/source` at `18bdbb7`. `shaka doctor --root` reported `HEALTHY` with `host antigravity (detected)`, `Install state — A6`, `Usage source — 1 openable antigravity source(s)`, `Machine alias — m5`, and `google/gemini: agy on PATH`. Existing `~/.gemini/config/hooks.json` contained only `orca-status`; live `bin/install --agent antigravity` hook installation and update preservation were not exercised outside unit tests. |
| Sandbox behavior | In this host configuration, `run_command` ran `mise` Ruby 3.4.6, the installed helper under `~/.local/share/shaka/source`, `git`, and `gh` without `Operation not permitted` errors. A live `agy -p "Reply with OK only." --output-format json --sandbox --disable-slash-commands --effort low --print-timeout 30s` call from `/tmp` exited `0` in 5.12s with valid JSON (`status: "SUCCESS"`, `conversation_id`, `thinking_tokens: 20`, no routed model ID). Shaka's sandbox-diagnostic and old-Ruby error messages are covered by synthetic unit tests (`test/sandbox_diagnostics_test.rb`); live `proceed-in-sandbox` refusals and macOS system Ruby 2.6 fallback were not observed on this pre-approved host. |
| Validation | Baseline Antigravity and docs tests (`docs_navigation_test.rb`, `antigravity_install_test.rb`, `antigravity_usage_test.rb`, `local_review_gemini_test.rb`) passed (101 runs, 966 assertions, 0 failures). On candidate commits `5241b8f1` and `94440d88` (based on `4b39299e`), `bin/check-docs-navigation` passed (all 47 published pages checked) and `shaka evidence run --command validate_local` passed the full suite (`6,267` runs, `42,181` assertions, `0` failures, `14` skips across 8 workers) and bound cleanly with `evidence bind`; an earlier pre-rebase candidate based on `18bdbb76` also passed `validate_local` (`6,232` runs, `41,280` assertions, `0` failures, `14` skips). |
| Local review | `shaka reviewer --implementer google/gemini` selected `anthropic/claude` and `openai/codex` (`different_provider`, satisfying `provider_coverage: [anthropic, openai]`); `doctor --startup-review` passed for both. `shaka review run` completed both reviewers in a shared ledger across two candidate heads (`anthropic/claude` `claude-sonnet-5-5` and `openai/codex`, surfacing contract and wake-guidance findings). `google/gemini` was not listed in `shakacode/shaka`'s configured `local_review_agents`, so `doctor --startup-review --reviewer google/gemini` refused it as unconfigured (`agy` CLI print-mode execution was probed directly above). |
| Issue start and WIP metadata | `shaka start` on `#1396` rejected a display model string (`"Gemini 4 Neon"`) against the native transcript model (`"gemini-4-neon-high"`), then published `#1396#issuecomment-7253286362` with `m5 · Antigravity · p4r8` and `conversation://8a6a3aa4-7d0b-4908-b74d-e67d0725a844` (`alias`, `host`, `tag`, and `thread` all `available`). Live PR description creation, copyable locator rendering, and Ask handoff were not yet exercised when this table was recorded. |
| Usage and timings | `shaka usage --format json --since-time 2026-11-29T08:38:00Z` read the live Antigravity transcript (13 responses in the initial check), reported `gemini-4-neon-high`, effort `high`, uncached input, cached input, output, and a Gemini paid-tier list-price USD estimate, and marked `reasoning_output`, `cache_writes`, `routed`, and `credits` as `UNKNOWN` (`complete: true`, `Native usage is PARTIAL`). Transcript-derived PR agent-time timings (`#1402`), chat auto-rename (`#1405`), and Antigravity Control Towers (`#1395`) were still in-flight and not on `main` at `18bdbb76`. |
| Not tested | Interactive `agy` CLI delivery session (only print mode was probed), live `proceed-in-sandbox` refusal on an unapproved host, live `bin/install --agent antigravity` writing `~/.gemini/config/hooks.json` outside unit tests, live `shaka review run --reviewer google/gemini` through the adapter, PR description copyable locator rendering (pending PR creation), and live `shaka pr watch --comments-only` comment arrival after an Ask handoff. |

### Antigravity 2.0 reactive-wakeup probe

These observations extend the [#419](https://github.com/shakacode/shaka/issues/419)
feedback-resumption record for Antigravity desktop `2.36.0` (`hub-2.36.0`). Times
are UTC.

| Fact | Antigravity desktop 2.36.0 (`hub-2.36.0`) |
| --- | --- |
| Shaka revision | `18bdbb762d3828439bf870130f7777e0d76a768c` |
| Resumption mechanism tested | A background `run_command` task (`WaitMsBeforeAsync: 500`) left running when the turn ended. When it exits, Antigravity delivers a high-priority system message and starts a new turn in the owning chat. |
| Isolation probe result | Observed across three background tasks with no user message between turns: (1) baseline test run started at 08:44:27, exited `0` at 08:47:38 (189.01s), woke next turn at 08:47:38; (2) `validate_local` started at 08:49:17, exited `0` at 09:31:30 (2,528.39s), woke next turn at 09:31:30; (3) local review batch started at 09:33:35, exited `0` at 09:36:10, woke next turn at 09:36:10. |
| Merge preference | Ask |

| Case | Result |
| --- | --- |
| Background `run_command` exit resumes the chat | Observed (three runs above, up to 42 minutes elapsed) |
| `shaka pr watch --comments-only` timeout resumes the chat | Not yet run |
| Ordinary comment resumes the chat | Not yet run |
| Review summary resumes the chat | Not yet run |
| Inline comment resumes the chat | Not yet run |
| Actionable feedback withdraws merge readiness | Not yet run |
| Interactive `agy` CLI session resumes on background exit | Not tested |

## December 2026 T3 Code four-provider trial

These observations were made on December 11, 2026 UTC (December 10 local) at Shaka
revision `6d84c259b74ddc68823db5013f23064347b5f956` on macOS (`m5`) with T3 Code
`t3 v0.1.15`, Ruby `3.4.6`, Git `2.54.0`, `gh 2.106.0 (2026-11-25)`, `agy 1.5.20`,
`claude 2.1.318 (Claude Code)`, and `codex-cli 0.177.1`. They cover one top-level
Antigravity session (`gemini-4-neon-xhigh`, effort `xhigh`) and three read-only
delegated child probes on Codex (`gpt-6.2-sol`, effort `low`), Claude Code
(`claude-sonnet-5-5`, effort `low`), and Cursor (`grok-4.7`, reasoning effort
`low`). They do not establish the same behavior in other T3 Code versions,
top-level threads on the other three providers, restricted sandboxes, or other
operating systems.

| Capability | Antigravity (top-level) | Codex (delegated) | Claude Code (delegated) | Cursor (delegated) |
| --- | --- | --- | --- | --- |
| Installation and skill discovery | Linked `~/.agents/skills/shaka`, `~/.claude/skills/shaka`, `~/.cursor/skills/shaka`, and `~/.gemini/config/skills/shaka` to `~/.local/share/shaka/source/skills/shaka`. `shaka install --verify` passed at `6d84c25`. `/shaka` loaded. | `/shaka` visible at `~/.agents/skills/shaka/SKILL.md`. | `/shaka` and `writing-for-agents` visible. | `/shaka` visible in available skills. |
| T3 Code environment markers | `T3CODE_CLI_PATH`, `T3CODE_DESKTOP_HOST_SCOPE`, and `T3CODE_THREAD_ID` (UUID) set. | `T3CODE_CLI_PATH`, `T3CODE_DESKTOP_HOST_SCOPE`, and `T3CODE_THREAD_ID` (non-UUID) set. | `T3CODE_CLI_PATH`, `T3CODE_DESKTOP_HOST_SCOPE`, and `T3CODE_THREAD_ID` (non-UUID) set. | `T3CODE_CLI_PATH` and `T3CODE_DESKTOP_HOST_SCOPE` set; `T3CODE_THREAD_ID` unset. |
| Inner host session markers | `ANTIGRAVITY_CONVERSATION_ID` (UUID) set. | `CODEX_THREAD_ID` (UUID) set. | `CLAUDE_CODE_SESSION_ID` (UUID) set; desktop tools `set_session_title` and `get_session` absent. | `CURSOR_CONVERSATION_ID` (42-character non-UUID) set. |
| `shaka doctor` (`6d84c259`) | Exited `0`, `DEGRADED`, detected `host antigravity`, Install state `A4`, machine alias `m5`, 1 openable usage source. Degraded only on Antigravity duplicate-skill warnings across symlinked skill folders (11 names before adding `t3dotgg/tstack` skills at `1b7c50e`; 21 names after). | Exited `0`, `DEGRADED`, detected `host codex`, 1 openable usage source; degraded only on the same Antigravity duplicate-skill check. | Exited `0`, `DEGRADED`, detected `host claude-code`, 1 openable usage source; degraded only on the same Antigravity duplicate-skill check. | Exited `0`, `DEGRADED`, detected `host cursor`; degraded on both the Antigravity duplicate-skill check and Usage source (`no cursor session source; Cursor stop-hook usage is not readable yet`). |
| `shaka usage --commit "$(git rev-parse HEAD)" --contribution implementation --format json` | Exited `0`: `gemini-4-neon-xhigh`, effort `xhigh`, paid-tier list-price USD estimate; `routed`, `reasoning_output`, `cache_writes`, and `credits` `UNKNOWN`; `Native usage is PARTIAL`. | Exited `0`: `gpt-6.2-sol`, effort `low`, `$0.034066`. | Exited `0`: routed `claude-sonnet-5-5`, effort `low`, `$0.353038`, 2 responses, `complete: true`, `Native usage is PARTIAL`. | Exited `0`: `record.responses: []`, `model`/`effort`/`usd` `UNKNOWN`, note reported no readable Cursor stop-hook records (`covers_task: false` under default latest-turn selection). |
| T3 Code MCP tools | Exposed `orchestrator_capabilities`, `delegate_task`, `task_status`, `tool_search`, `tool_call`, and deferred `t3_thread_read`, `link_pull_request`, `link_pull_requests`, `watch_pull_request`, and `unwatch_pull_request`. | Exposed `t3_thread_read`; `watch_pull_request` absent. | Exposed `t3_thread_read`, `link_pull_request`, `pull_request_*`, and `ci_logs`; `watch_pull_request` absent. | Exposed `t3_thread_read`; `watch_pull_request` absent. |

### Observed behavior and gaps

- **Outer-host detection:** At `6d84c259`, Shaka detects only the inner provider's session variable and does not surface T3 Code as an outer host. Because `T3CODE_THREAD_ID` was unset in the Cursor probe, checking `T3CODE_THREAD_ID` alone would miss Cursor; `T3CODE_DESKTOP_HOST_SCOPE` and `T3CODE_CLI_PATH` were set in all four probes.
- **Chat links and wake boundaries:** Codex and Claude Code still expose `CODEX_THREAD_ID` and `CLAUDE_CODE_SESSION_ID` inside T3 Code, so standalone `codex://` or `claude://` chat-link and standalone Codex wake assumptions do not match T3 Code's outer session. No OS-openable `t3code://` deep link was verified.
- **Cursor conversation ID shape:** The delegated Cursor probe reported a 42-character non-UUID `CURSOR_CONVERSATION_ID`, which does not match `Shaka::CursorUsageStore::IDENTITY` (36-character hex/hyphen pattern at `6d84c259`), so source discovery returned no files before inspecting `~/.cursor/shaka-usage`.
- **Duplicate-skill warnings:** Symlinking the same skill directory into all four provider skill folders (`~/.agents/skills`, `~/.claude/skills`, `~/.cursor/skills`, and `~/.gemini/config/skills`) puts links to the same target in both `~/.agents/skills` and `~/.gemini/config/skills`, triggering Antigravity duplicate-skill warnings in `shaka doctor` at `6d84c259`.
- **Delegation, validation, and local review:** In the top-level Antigravity session, `delegate_task` (`isolation: "worktree"`) ran isolated worktree tasks under `~/.t3/worktrees/shaka/` and resumed the parent thread upon completion without a user message between turns. `shaka evidence run --command validate_local` and dual-provider `shaka review run` (`claude/claude-sonnet-5-5` and `codex/gpt-6.2-sol`) completed normally from the T3 Code Antigravity shell without sandbox errors.
- **Not tested:** Top-level (non-delegated) T3 Code threads on Codex, Claude Code, and Cursor; live Cursor stop-hook record persistence and deferred usage refresh inside T3 Code; live Claude Code hook firing inside T3 Code (only hook presence in `~/.claude/settings.json` was inspected; one combined shell command hit a removal safety check whose source was not verified); live `watch_pull_request` / `unwatch_pull_request` wake timing; comment-triggered Ask resumption; and restricted-sandbox or non-macOS T3 Code hosts.
