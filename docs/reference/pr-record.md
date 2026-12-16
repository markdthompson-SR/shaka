# PR record details

Start with the [decision guide](../pr-verification.md) when deciding what to
do with a PR.

## Verification results

In the PR description, **Verification** summarizes the checks and reviews.
Results name the commit they cover. Expand **Evidence and limitations** for
supporting results:

- **Not verified** names a claim or behavior that remains unproven.
- **Setup gaps** names reviewers that could not complete as configured and how
  many completed. A Codex reviewer whose sandbox could not start is identified
  as reading only the diff.
- **Merge limitations** names something that should hold the merge until resolved.

Tests support the behavior they exercised. A review with no findings still has
coverage limits. The agent reports these limits; Shaka does not prove the reports
are complete. See [what is enforced](../workflow.md#what-is-enforced).

Under **Shaka metrics → 🤙 Shaka details** (**Details** on PRs published before
that fold), **Shaka settings used** shows how long each
check ran and on what kind of machine, such as
`27m on m5 (Apple M5 Max, 18 cores, 128 GB RAM, 3 GB free, load 140→450)`.
The hardware and the load at start and end help you tell a busy machine from slower
hardware; they are context, not proof of the cause. For the machine, this table
shows only your [machine alias](../coding-agents.md#name-your-machines), CPU model,
core count, total and free memory, and load at start and end, never the host name
or paths. The alias is the one name you choose. Shaka checks that it isn't this
machine's host name, not that it leaves out your user name, so pick one that
doesn't identify you, such as `m5`. WIP Details is separate: team setup shows your
checkout path, and new individual setups hide it. You can
[change either](../settings.md#wipinclude_checkout_path).

The **Code Review** link opens the review record. Check coverage, unresolved
findings, and the number of rounds. Repeated rounds can signal work worth
investigating. Detailed findings remain available for later agent analysis.

After a documentation-only update on a same-repository PR, find the original
validation result and tested commit under **Evidence and limitations**. Open
**Code Review** for the reviewers of the new commit, any configured coverage or
sandbox gaps, and the review findings. A permitted review skip appears in the
PR evidence with its reason.

<a id="human-review"></a>

## Risk and review

The lead line shows the checkpoint's **Risk** for the current commit beside its
**Recommendation**, with a colored mark: 🟢 low, 🟡 medium, 🔴 high, and ⚪ when no
level shows. The section repeats the mark. Shaka reads the level from the checkpoint published for that
commit and applies the repository's high-risk areas to its changed files, as merge
does. A blocked checkpoint's level still shows, though merge waits for a ready one.
Low is meant for auto-merge with a later audit, medium for a person to merge after
a skim, and high for a careful review that starts with the verification. A change in
one of the repository's [`high_risk_areas`](../settings.md#high_risk_areas) always
counts as high. Under `auto`, [`merge.auto_merge_max_risk`](../settings.md#mergeauto_merge_max_risk)
sets the highest rating the agent merges without you; the default is low.

The **Risk and review** section follows Intent and precedes Verification. It shows
the rating and the information specific to this PR:

- **Flagged by the implementer**: code needing particular attention, each with its reason.
- The checkpoint reviewer's reasons, quoted. When a rule determines the rating,
  the first matching rule and file appear beside it. Low-risk reasons are folded.
- Your repository's own risk record, folded, when your
  [PR evidence guide](../settings.md#project_guidance) asks for one.

The checkpoint shows the matching rule and the reviewer's reasons. Open
**Risk definition** in the checkpoint for general review guidance. If the checkpoint lists
**What automatic merging would do**, expand it to see additional reasons the PR
would be held, such as a hold label or a size limit.

Until the checkpoint rates the current commit, the level reads **not rated yet**.
When Shaka reads no repository settings, because the repository has none or the agent
published without them, the level checks only Shaka's default high-risk areas, and the
section says so. An area your repository adds could raise it. Merge never uses this line: it rates the
commit again from the checkpoint and your settings.

## Checkpoint

Open **Checkpoint**, linked near the top of the PR description, for the assessment
of whether the result solves the problem, earns its maintenance cost, and has
supporting evidence. When the PR has a **Code Walkthrough**, it explains the implementation;
ask the agent for one if you want it.

| Label | Meaning |
| --- | --- |
| **Recommendation** | What the task owner proposes doing next. |
| **Recorded decision** | Guidance accepted or acted on under existing authority. |
| **Reviewer recommendation** | The reviewer's view, before the owner records a recommendation. |
| **No recommendation yet** | The owner has not recorded a recommendation for this commit. |
| **Not published yet** | The linked report is not available yet. |
| **Merge after maintainer decision** | A question or concern needs your decision before merging. |
| **Draft: mark it ready for review before merging** | The recommendation is Merge, but the PR is a draft, which GitHub cannot merge. |

A draft means Shaka is not recommending a merge yet. When a checkpoint blocks the PR,
Shaka makes it a draft. When a later checkpoint recommends Merge, Shaka marks it ready
for review, even if someone else made it a draft. That notifies the people GitHub asks
to review and starts any automated review that skips drafts. Shaka never asks you to
merge a draft.

The reviewer's conclusion is **Proceed**, **Simplify/reframe**, or **Do not merge**.
The verification verdict names the weakest claim and the suggested check.
Substantive unresolved concerns hold readiness and `auto` even when checks pass.
With **Proceed**, you can explicitly accept a listed concern; the agent records
it under **Concerns recorded as accepted by the maintainer**. With **Simplify/reframe**,
you can also override the verdict to ship the same commit once every listed concern is
accepted; the agent records that decision under **Verdict override recorded by the
maintainer** and keeps the reviewer's verdict visible. Shaka checks that
decisions are recorded, not who made them or whether they are sound. Neither overrides
**Do not merge**.

The checkpoint also judges verification as **Adequate**, **Adequate, with gaps the
reviewer judged acceptable**, **Inadequate**, or **Cannot judge**. The reviewer's
acceptance of a gap is not yours. With Ask, the verdict informs your decision.
With `auto`, **Inadequate** or **Cannot judge** stops merging until you approve that
commit. A recommendation grants no merge authority. See
[checkpoint settings](../settings.md#checkpoint).

## Human comments

When people leave feedback, Shaka highlights it near the top of the PR description
under **Human comments**, with links to comments and responses and what remains
open. The list reflects the agent's last read of GitHub comments. Guidance given
only in chat is not included.

Untrusted comments appear as linked **Unverified** entries without quoted or
summarized content. See [review safety](../workflow.md#trust-model) and
[human-comment settings](../settings.md#pr_descriptionshow_human_comments).

Comments that only run a command, such as `+deploy`, can be
[left out of the list](../settings.md#pr_descriptionignored_human_comments).

## Skills used

Under **Shaka metrics**, expand **🤙 Shaka details** (**Details** on older PRs), then **Skills used**, to see the
skills the agent reported during planning,
implementation, review, and integration, with their sources and revisions when
available. **Agent-reported** means the agent says it applied the skill. The agent
selects **Corroborated** when a record confirms the skill was invoked or loaded.
Shaka checks the shape of these entries, not that record or whether the agent
followed the skill, and the list may be incomplete. Shaka itself is not listed;
**Execution details** names the Shaka version that ran.

Some skills come from a skill pack, a set of skills published together, such as
[pstack](../pstack.md). When the agent knows a skill's pack, the table adds a **Pack**
column naming where the pack is published, such as `cursor/plugins/pstack`. The agent
names the original pack even when you installed a fork or a copy that renamed its
skills, so `pstack-tdd` from a fork still shows `cursor/plugins/pstack`. To see how
often a pack was used, search your PRs for that one value. You don't need to do anything;
the agent fills it in.

## Before and after merge

When actions outside the code are needed, the PR description includes a **Before
and after merge** section. It names the action, owner, timing, and how to confirm
completion. Merging alone does not configure a service, migrate data, or deploy
the change. See [release responsibilities](../releases-after-merge.md).

## Merge approval

Under Ask, a GitHub **Approve** review also grants merge authority when it comes
from someone you named as a merge approver for the task. Required GitHub approval
still needs an eligible reviewer; chat approval does not replace it. GitHub does
not let PR authors approve their own PRs. Return to the owning chat unless its
handoff names active automatic follow-up.

Under `auto`, every reported check must pass; skipped and neutral count as passing.
A job that has not started is unseen, so make a check required if it must always
hold the merge. Failed optional checks return work to you, except one the agent names
as failing on the PR's target branch too ([failures the target branch shares](../working-with-shaka.md#choose-a-merge-policy)). An `auto` merge normally
gets the `auto-merged` label; queued merges and failed label writes are exceptions.

If GitHub needs a branch update, the agent refreshes the PR's evidence and
review. On a same-repository PR, prior local results and accepted limitations
can still apply when a changelog or other documentation edit is the only change
to the PR's patch.
Required checks apply to the new commit. Your decision carries forward if the
approved behavior is preserved. A branch rule may still require fresh GitHub
approval. Changed behavior returns to you.

## Fixes after review

A fix for a review finding is a new commit. The agent is asked to refresh the PR's
evidence for it as below. When the agent merges, Shaka checks that the checkpoint,
or your skip, and any required review cover the merged commit, and GitHub enforces
required checks; the other rows rely on the agent. See
[what is enforced](../workflow.md#what-is-enforced).

| Part | After the fix |
| --- | --- |
| The finding's thread | A reply with how the problem was reproduced, and the fix commit |
| Local validation | Rerun affected checks. A documentation-only fix on a same-repository PR can reuse prior local results. |
| Required checks | Apply to the new commit |
| Local review | The configured reviewers review the new commit |
| Checkpoint | Run again; merging needs a checkpoint, or your explicit skip, for that commit |
| Code walkthrough | Reused, with only the affected steps rewritten, when the commit repairs specific findings and leaves the goal, scope, dependencies, and settings unchanged |

Evidence for an earlier commit stays labeled with that commit. To skip the
checkpoint for one fix, tell your agent and give a reason, which appears as a
note on the PR:

```text
Skip the checkpoint for this fix; it only corrects a typo the review found
```

Shaka requires a reason but does not judge it. The PR can still merge, and it shows that no
checkpoint review ran for that commit.
A skip does not settle findings or concerns already published.

## Merge messages

A **squash merge** combines the PR's commits into one. Open **Checkpoint** near the
top of the description for the prepared title and body, and copy them into
GitHub's fields. If the checkpoint was explicitly skipped, the agent publishes a
separate message comment. Use the message for the commit you reviewed.
The agent supplies the message when it merges for you.
Git history does not link PR or issue numbers. When the agent publishes the
message, Shaka's result lists each standalone `#N` or `owner/repo#N`
reference, other than the PR's own, as a reminder.
The agent keeps closing references and URLs. It explains or drops a bare
number that says nothing about what that PR or issue did.

A **merge queue** provides no message fields. Add the PR to the queue instead.
Its repository settings control the message. Shaka's own merge refuses a queue
that copies the full PR description into Git history, or whose settings cannot
be read. The checkpoint warns you before you add the PR through GitHub.
For squash queues, choose **Default message** for branch commit messages or
**Pull request title** for the PR title.

For ordinary squash merges, choose **Pull request title** under GitHub's
**Settings → General → Pull Requests → Allow squash merging** to start from the
PR title and an empty body.

## Visual evidence

For changes to an existing screen or page, one annotated image puts Before and After
side by side with numbered callouts, and the original captures go in
collapsed details. Brand-new screens with no comparable before view lead with an
annotated after capture. Recordings can show a flow and animations. The explanation names what was tested
and what remains unverified. When the agent posted a UI check, the **Screenshots** link
beside **Checkpoint** at the top of the description opens the latest one. The link appears
when the same GitHub account publishes both. The check's heading names the commit it shows.
Captures and tests provide different evidence:

| Change | Useful evidence |
| --- | --- |
| Layout, styling, or visible output | Annotated before-and-after desktop and mobile screenshots. |
| Interaction, animation, or timing | A recording, with screenshots where useful. |
| Backend or command-line behavior | Focused tests and concise before-and-after output. |

After a later commit, the agent posts a new check for that head and folds the older one.
Earlier captures it did not refresh stay in a collapsed Earlier evidence section, labeled
with the commit that captured them, so old screenshots never pass as proof for the new head.

## Diagrams

A walkthrough diagram explains how the pieces fit together. It does not prove
the change works. A duplicate-refund fix might show both callers reaching one check:

```text
RefundsController#create ──┐
RefundRetryJob#perform ────┴── Refunds.issue
                               ├── RefundPolicy.check      refuses a second refund (new)
                               └── PaymentGateway.refund   reached only after the check passes
```

A smaller change can use a sentence: "RefundPolicy.check now rejects refunds
larger than the original charge." No call order changed, so no diagram is needed.

## Notes on the diff

The walkthrough can leave a few notes on the changed lines, written for you as the
reviewer. Each says how to read the lines it sits on: where to start, what to read
closely, what to skim, or an alternative the code rejected. Notes are reading
guidance, not findings to fix. For the duplicate-refund fix:

> **Start here:** this check is the whole behavior change; the controller and
> retry job only call it.

When a newer walkthrough replaces an older one, it deletes the older notes nobody
replied to, so they do not repeat as duplicates, except in a
[cloud session](../cloud-sessions.md#reviewers-in-the-cloud). Notes with a reply stay. Reply to a note
like any review comment, then ask your agent to answer it; it replies and resolves
the thread.

## Recovery

Reverting code may not undo sent emails, issued refunds, or changed data. Look for
recovery consequences in the description's details, or in the walkthrough when the PR
has one, before merging. The agent writes this
assessment; missing recovery details do not establish that a revert is enough.

A **return point**, labeled C1, C2, and so on in the PR description, connects earlier
human guidance to a code revision. See [revising earlier guidance](../working-with-shaka.md#revise-earlier-guidance-and-try-again)
for recovery limits and how to try another direction.

## Performance and blocked work

For a speed claim, look for a comparison with the previous version, tested
conditions, and a result: faster, slower, no meaningful difference, or inconclusive.
If unmeasured, the PR should say so. Regressions, inconclusive results, or no gain
for an intended speed-up return for repair or your acceptance.

An existing failure can leave unrelated work in a **blocked draft**. The PR should
show the failure without the change and name what happens next. It is not ready
to merge; accepting a known failure does not waive required checks, security,
trust, or repository protection.

For unfinished work and attention labels, use [the task guide](../working-with-shaka.md#find-prs-waiting-on-you).
For measurements, use [usage and cost](usage-and-cost.md) and [timings](timings.md).
