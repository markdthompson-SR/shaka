# Deliver from T3 Code

When a tool below is deferred, use the host's tool discovery (`tool_search` and `tool_call` where available).

When Shaka receives a “full send” request, make routine decisions within
the authorized scope. Keep Shaka as the sole delivery owner. Skip Tstack’s
`full-send` commands and permissions. The phrase leaves Intake’s merge
preference and Finish’s gates unchanged. If another owner is active,
[verify the handoff](t3-takeover.md) before writing.

For Tstack `modernize`, [apply the read-only rules](t3-modernize.md) before
any Intake question or PR write. Skip direct invocation.

For Tstack `council` feedback on a diff or a `sol-loop` request or result,
apply the [handoff limits](t3-review-findings.md) now. Once Intake verifies
the target checkout, return there to check the findings before deciding
whether the task needs changes.

## Name the thread

Read the current thread first with `t3_thread_read` (using the current ID from
host context) and follow the workflow's naming rules: preserve user-chosen
titles and titles of unknown provenance, and rename only when the workflow
authorizes it (such as an untitled thread or updating a title Shaka itself set
from `PREFIX #ISSUE · ...` to `PREFIX PR #NUMBER · ...` when creating or
adopting the PR). When renaming is authorized, call `t3_thread_update` with
`action: "rename"` and `title` (omitting `threadId` to target the current
thread) and read back `thread.title` with `t3_thread_read` before publication.
For `wip.task`, use the public-safe `thread.title` read back before
publication. If the ID or readback is unavailable, follow the
[WIP title fallback](delivery.md#recover-an-unfinished-pr).

For issue starts and PRs, use `T3 Code` for the host in WIP Owner.
Set Chat link (`wip.thread`) to `UNKNOWN`. The `t3-thread://` link
from `t3_thread_read` opens an in-app thread. A public OS locator has yet to be verified.

## Take over work

For a thread, branch or PR takeover, [verify the handoff](t3-takeover.md)
before changing the checkout. Skip direct invocation of Tstack’s `takeover`.

## Worktrees

If the thread already has the task worktree, continue there. Otherwise follow
Shaka's normal checkout and branch checks; do not start an unverified
`t3_worktree_handoff` transition unless the user explicitly asks to move the
thread into a T3 Code worktree.

## Link the issue and PR

When Tstack's `file-pr` is active, [use it only for drafting](companion-skills.md#draft-with-tstacks-file-pr).

When `link_issue` is available on issue intake, call it with the full issue URL.
When `link_pull_request` is available after creating, pushing to, or adopting a
PR, call it with its full URL. If a linking tool is unavailable or fails, report the missing link and
continue delivery.

If a PR was created with `pull_request_create` or another writer,
reconcile it with the local checkout and run `shaka branch accept --root DIR --head SHA`
before continuing under Shaka.

## Write PR comments with Tstack

When Tstack’s `leaving-pr-comments` is active, use it only for comment prose.
Shaka owns commits, PR descriptions and [feedback](continued-feedback.md#4-answer-each-new-request-once).
Give `reply` the conclusion and evidence without Tstack’s note. Shaka signs
the reply. Distinguish facts from judgment. Remove private details, including
in quotes and attachments, before Markdown preview.

Confirm `reply` succeeded with the posted reply’s `html_url`. If missing or
uncertain, verify the URL, account, target, key and current answer through
`comments --head SHA`. Retry with the same key and target only for a confirmed
missing or stale answer. If inconclusive, report the uncertainty and leave the thread open.

## Watch the PR

Use the workflow's full handoff command and attention rules, including QA and
the configured CI review threshold. Omit `--woken-by` and use
[manual follow-up](continued-feedback.md#when-automatic-follow-up-is-unavailable)
in WIP Details and the reply. Skip `shaka pr watch` and optional
`watch_pull_request` registration until cross-provider wake behavior is verified.

When Tstack’s `babysit-pr` is active, apply [its scope, triage and host-required watch steps](t3-babysit-pr.md)
before acting on branch or handoff results, including on every wake.
