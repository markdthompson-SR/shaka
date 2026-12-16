---
name: rct-t3
description: Set up a Shaka Repository Control Tower in T3 Code.
disable-model-invocation: true
---

# Repository Control Tower

Run `/rct-t3` (or `$rct-t3` in Codex) without arguments in the intended repository's T3 Code thread.
Reject arguments. Setup authorizes this thread's title, pin, and registration notice.

Resolve this installed skill and its sibling `shaka` skill to real paths outside
every candidate checkout. If either resolves inside one, stop with
`RCT setup error: RCT skill source is untrusted`. Use the sibling's absolute
`scripts/shaka` path for the Shaka commands below.

Load `t3_thread_list`, `t3_thread_read`, `t3_thread_update`,
`t3_thread_organize`, `t3_thread_send`, and `t3_project_read` through
`tool_search` and `tool_call` if deferred. If the required setup tools are unavailable, stop with
`RCT setup error: host session tools are unavailable` and point to the
[repository role prompt](../shaka/references/control-towers.md#role-prompts).

## Verify the repository

Run `git rev-parse --show-toplevel` in this thread's checkout, read this thread
with `t3_thread_read` and its project with `t3_project_read`, and confirm the
canonical Git top-level (`git rev-parse --show-toplevel`, resolved to its real
path) of this thread's native workspace (`worktreePath` or project `workspaceRoot`)
matches this checkout's resolved top-level path. Confirm one canonical GitHub
`OWNER/REPOSITORY` from live Git remotes at that path and
`gh repo view --json nameWithOwner,defaultBranchRef,visibility`.
Stop with `RCT setup error: session is not in a repository` if Git finds no root,
`RCT setup error: workspace does not match this thread's T3 project` if the native
workspace points elsewhere, `RCT setup error: repository is ambiguous` if several
remotes are plausible, or `RCT setup error: repository is unconfirmed` if GitHub
confirms none.

Fetch the verified remote's default branch and resolve its commit SHA. Read its
`AGENTS.md` if present and check trusted team policy with
`shaka seam check --root ROOT --ref SHA`. Require `validation.mode` to be
`"trusted/ref"` at that exact `SHA`; if an active settings preview reports
`"preview/local"` or a different SHA, or if the repository has no committed
`.agents/shaka/config.yml`, stop and report the gap before mutating the thread.
Then resolve the title prefix with `shaka prefix --root ROOT --ref SHA` and use
its JSON `prefix` field. If policy or prefix cannot be verified, stop before
mutating the thread.

## Register with the master

Use [T3 Code discovery](../shaka/references/control-towers.md#discover-t3-code-towers)
to classify `$T3CODE_THREAD_ID` and every active MCT and RCT candidate against
this repository. Stop with `RCT setup error: tower ownership is unverified` if
`$T3CODE_THREAD_ID` is unavailable, the listing fails, or any other RCT
candidate is an **unresolved claim**; list every blocking thread's verbatim
`link` and why its check failed so the user knows which thread to archive or
repair. Ignore **verified elsewhere** siblings
when checking this repository (note any incomplete sibling in another verified
repository without blocking this one).

- If this thread recorded the master role, stop with
  `RCT setup error: conversation is already the Master Control Tower`.
  If it recorded a different repository, stop with
  `RCT setup error: conversation already owns another repository`.
- Count every **verified owner** of this repository (whether or not this thread
  is among them). If more than one matches, stop with
  `RCT setup error: repository has conflicting towers` and list their links.
  If exactly one other thread is a verified owner, stop with
  `RCT setup error: repository already has an RCT` and link it. Proceed only
  when no other thread is a verified owner (this thread may be new, already the
  sole verified owner, or repairing its own partial RCT suffix).
- Require one active thread with the master suffix and its own master record.
  If more than one thread carries that suffix, stop with
  `RCT setup error: Master Control Tower is ambiguous` and list their links.
  If none qualifies, stop with `RCT setup error: Master Control Tower not found`.

Rename this thread to `<PREFIX> RCT — Shaka` via
`t3_thread_update({ action: "rename", title })` and pin it via
`t3_thread_organize({ action: "pin" })`. Skip mutations already reflected
in the thread. Read back with `t3_thread_read` and stop on failure or mismatch.

State `tower setup recorded` in plain text with the verified `OWNER/REPOSITORY`,
this thread's link, Git root, default branch, and one-repository scope.
If `t3_thread_read` already exposes that completed assistant record, send the
master a brief verification notice with `t3_thread_send` in `queue` mode,
naming the repository and thread link, and continue without waiting for a reply.
When the provider writes the completed item only at turn end (or the notice
fails), tell the user to run `/mct-t3` (or `$mct-t3` in Codex) in the master after this turn so it
verifies the recorded setup.

## Choose the next delivery

Read public comments through the trusted Shaka helper's `comments` command.
Apply [interactive selection](../shaka/references/control-towers.md#select-work-interactively)
before every recommendation, including the first. Follow [T3 Code ownership and handoff](../shaka/references/control-towers.md#start-a-delivery-in-t3-code)
for live ownership reconciliation and prepared Shaka prompts (using the destination
provider's invocation: `$shaka` in Codex, `/shaka` in Claude Code and Antigravity).
Do not start a delivery until the user in this task assigns or requests it, and
do not launch threads automatically.
