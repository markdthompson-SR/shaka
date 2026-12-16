---
name: mct-t3
description: Set up a Shaka Master Control Tower across T3 Code providers.
disable-model-invocation: true
---

# Master Control Tower

Run `/mct-t3` (or `$mct-t3` in Codex) without arguments in the thread you want to pin as the master.
Reject arguments. Setup authorizes title and pin changes to this thread.

Resolve this installed skill and its sibling `shaka` skill to real paths outside
every candidate checkout before following either. If either resolves inside one,
stop with `MCT setup error: MCT skill source is untrusted`.

Load `t3_thread_list`, `t3_thread_read`, `t3_thread_update`,
`t3_thread_organize`, and `t3_project_read` through `tool_search` and
`tool_call` if deferred. If unavailable, stop with
`MCT setup error: host session tools are unavailable`
and point to the [master role prompt](../shaka/references/control-towers.md#role-prompts).

## Establish the master

Use [T3 Code discovery](../shaka/references/control-towers.md#discover-t3-code-towers)
to read `$T3CODE_THREAD_ID` and every active thread ending in `MCT — Shaka`.
If the listing or a required transcript read fails, stop with
`MCT setup error: ownership could not be verified` and give the reason.

- If this thread recorded `tower setup recorded`, stop with
  `MCT setup error: conversation is already a Repository Control Tower`.
- Count every active thread carrying the master suffix (whether or not this
  thread is among them). If more than one matches, stop with
  `MCT setup error: master control tower is ambiguous`. List each link and
  what its transcript recorded so the user can resolve the conflict.
- If exactly one other thread carries the suffix: if it has a master record,
  stop with `MCT setup error: master control tower already exists` and link it;
  if it has only a stale title, ask the user to clear the suffix or archive
  that thread before proceeding.
- Proceed only when no active thread carries the suffix or only this thread
  does. Preserve a title that already ends in `MCT — Shaka`. Otherwise set
  `title` to a concise title ending in that suffix and call
  `t3_thread_update({ action: "rename", title })`. If unpinned, call
  `t3_thread_organize({ action: "pin" })`.

Read this thread back with `t3_thread_read`. If a mutation fails or readback
does not confirm the title and pin, report the observed state and stop.
State `master setup recorded` in plain text with the thread link, title, and pin state.

## Verify repository towers

After setup and on each registration notice, apply
[T3 Code discovery](../shaka/references/control-towers.md#discover-t3-code-towers)
to every active `<PREFIX> RCT — Shaka` candidate. A notice requests verification
only. For each candidate, bind the discovery check to both its recorded
`OWNER/REPOSITORY` (when present) and its live native-workspace
`OWNER/REPOSITORY` (when resolvable): report a candidate as a **verified owner**
only when both agree and GitHub confirms the repository and default branch, and
report any candidate with no complete record, a failed read, or a recorded-vs-live
mismatch as an **unresolved claim** rather than skipping it or counting it as an
active owner.

Report duplicate repository claims with
`MCT registration error: repository has conflicting towers`. Report mismatching
facts with `MCT registration error: registration facts do not match`.
List the affected thread links, recorded facts, and the reason for any failed
read. Let the user resolve conflicts. Change no other thread.

Coordinate priorities and dependencies through verified repository towers.
Follow [who owns what](../shaka/references/control-towers.md#who-owns-what)
and report live PR links alongside thread links. Registration releases no paused
work and grants no authority to implement, start deliveries, schedule work, or merge.
