# Reassess a stale PR with Tstack

From Intake through the review-only handoff, ask questions only in chat,
including about the checkout or a missing companion. This assessment is
exempt from publishing `decisions` and applying `awaiting-answer`.

At Intake’s problem check, after verifying the checkout, trusted settings and
resume state, read the installed [companion](companion-skills.md) as advice.
Tstack’s assumed rewrite permission does not carry over.

Check [ownership](delivery.md#recover-an-unfinished-pr) and `branch check`.
If the owner or remote head changed, preserve local work and stop for reconciliation.
Record the PR head, target branch, base tip and merge base from fresh refs.
Compare the goal, trusted feedback from `comments` and full diff with changes
since divergence and related open or merged PRs.

Report the evidence and any owed items in chat.
Stop before claiming work, changing the branch or writing to the PR, including WIP Details.

- **CLOSE** if the problem is obsolete or already solved. Show where.
- **REWORK** if the goal survives but the design conflicts with current APIs or
  ownership boundaries. Propose the smallest change.
- **MODERNIZE** if both still fit. Give Shaka the recorded revisions for a
  separately authorized update.

For that separate update, resume Shaka’s full workflow, including its
question and ownership rules. Standalone
[Finish](finish-pr.md) never rewrites commits. Before updating and immediately
before the guarded push, compare the live PR head, target and base tip
with the recorded revisions. Pause on unreadable refs.

On any mismatch or `behind_base`, withhold the push and reassess.
A different PR head requires the full assessment even if `branch check`
says `unchanged`. Only for an unchanged head and verified fast-forward of
the same target, check the full base delta instead, unless the verdict is
uncertain. If the change still fits and the update remains authorized,
restart the update on the new revisions through Plan, rebase and fresh
verification. Otherwise stop.

After each authorized rebase, inspect
`git range-diff OLD_MERGE_BASE..OLD_HEAD BASE_TIP..NEW_HEAD` and the final diff
for lost work or restored behavior. Resolve discrepancies, then carry the
revisions, comparison and conflict decisions into Verify and Explain for the new head.
