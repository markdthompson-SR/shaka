# Review the PR and improve the process

<a id="decide-what-happens-next"></a>

Shaka produces a pull request with an **evidence packet**: an explanation of the
change, checks and review results, visual comparisons when relevant, and what
remains unverified.

Use that record to decide what happens next. Keep it for regular retrospectives
that improve future work, including automatic merges.

See [Do pull requests still matter in the age of agents?](articles/pull-requests-in-the-age-of-agents.md)
for an illustrated example.

<a id="what-the-evidence-packet-gives-you"></a>
<a id="start-with-the-change"></a>
<a id="see-what-needs-your-decision"></a>
<a id="see-whether-human-review-is-needed"></a>
<a id="understand-the-limits-of-verification"></a>
<a id="check-how-review-went"></a>
<a id="check-that-the-evidence-is-current"></a>
<a id="pr-verification"></a>
<a id="read-a-pr-for-your-decision"></a>
<a id="answers-for-your-merge-decision"></a>
<a id="answers-for-your-next-decision"></a>
<a id="current-human-review-rating"></a>
<a id="checkpoint"></a>
<a id="decision-checkpoint"></a>
<a id="evaluation-checkpoint"></a>
<a id="check-the-latest-changes"></a>
<a id="see-a-current-pr"></a>
<a id="start-with-the-recommendation"></a>

## Find what needs your attention

Start near the top of the PR description:

| Look for | What it tells you |
| --- | --- |
| **Summary** and **Intent** | What changed, why, what users will notice, and whether it matches your request. |
| **Risk** and **Risk and review** | How carefully to review, and which code to read first. |
| **Verification** | What was checked and what remains unproven. |
| **Decisions to make**, when present | Questions needing your judgment, with options and a recommendation. |
| **Checkpoint** link | The assessment of whether the result is worth merging, including unresolved concerns. |

See [what each risk level asks of you](reference/pr-record.md#risk-and-review).
Inspect screenshots or try the changed feature when your judgment depends on the
result. When the agent posted a [UI check](reference/pr-record.md#visual-evidence) from the account
that publishes the description, the **Screenshots** link at the top opens it.
Open **Code Review**, or **Code Walkthrough** when the PR has one, for closer examination.
To get a walkthrough, ask the agent for one; see [`walkthrough.publish`](settings.md#walkthroughpublish).

Evidence should cover the version you're reviewing. Passing checks support a
decision; they do not settle every product choice or prove every claim.

## Walk through the code together

Ask for an interactive walkthrough when you want to understand a PR before deciding —
use `tour` as a shorter way to start one:

```text
/shaka tour https://github.com/OWNER/REPO/pull/123
```

In Codex, use `$shaka` instead of `/shaka`. In a chat that already owns a PR, or on a
branch with one open PR, you can just say `tour` (or `/shaka tour`).

The agent starts with a short numbered agenda, explains one concept at a time, and pauses for your
questions. You can use short replies (case-insensitive) as you go:

- Use `n` or `next` to move to the next concept.
- Use `p` or `previous` to go back. `b` and `back` also work.
- Enter a number from the agenda to jump to that concept.
- Use `s` or `skip` to skip the next concept and advance to the one after it.
  The agent summarizes if none remain.
- Use `q` or `quit` to end early and get a summary of what the walkthrough covered.

You can also ask questions or ask to go deeper, stay brief, or reorder at any pause.
Larger PRs get a lightweight coverage map that connects concepts to changed files and
tracks what has been covered.

The walkthrough follows a specific revision and refreshes when the comparison changes.
It complements a published Code Walkthrough and its selective notes on the diff.
Finishing or quitting the walkthrough does not approve or authorize merging the PR.

<a id="use-the-prepared-merge-message"></a>
<a id="approval-and-attention-labels"></a>
<a id="squash-merge-details"></a>
<a id="merge-queues"></a>

## Give feedback or merge

Explain the result you want in the owning chat. If you comment on GitHub, paste
the comment link into that chat.

Under **Ask**, tell the agent when you're ready:

```text
You can merge
```

You can also [merge through GitHub](reference/pr-record.md#merge-messages).
Confirm that its commit is the version you reviewed. Required checks and
approvals still apply.

Under `auto`, the agent merges when the change is ready.

<a id="check-the-cost-of-getting-the-result"></a>
<a id="revisit-a-merged-change"></a>

## Improve the process over time

Regularly ask your agent to examine completed PRs and what happened after merging.
Look for patterns in correctness, review rounds, repeated repairs, token use,
and timing.

Skills such as
[AI Hero's `/retro`](https://github.com/mattpocock/skills/blob/main/skills/engineering/retro/SKILL.md)
and [Poteto's `/reflect`](https://github.com/cursor/plugins/blob/main/pstack/skills/reflect/SKILL.md)
can help turn those lessons into improvements.

## Choose checks that match the change

Ask your agent to plan verification from the diff and your repository's rules.

> Before running checks, classify the changed files by what consumes them. Name
> the required checks and the smallest focused checks that exercise the change.
> Say what each check would prove and what would remain unverified

For a wording edit, inspecting the diff and resolving links may be enough.
If instructions change what an agent does, rehearse the affected decision from
its normal entry point. If a script, test input, or CI configuration changes,
include the code checks that cover it. Shaka runs your repository's configured
validation commands and honors its required checks. The prompt helps choose
additional evidence. Each repository decides whether its validator has a focused
path for prose-only changes.

<a id="request-changes-or-authorize-merging"></a>
<a id="supporting-reference"></a>
<a id="understand-the-recommendation"></a>
<a id="inspect-visible-changes"></a>
<a id="understand-how-the-change-works"></a>
<a id="understand-what-undoing-the-change-would-require"></a>
<a id="find-feedback-from-people"></a>
<a id="see-which-skills-contributed"></a>
<a id="revisit-an-earlier-direction"></a>
<a id="find-prs-waiting-on-you"></a>
<a id="check-for-steps-before-or-after-merging"></a>
<a id="check-claims-about-speed"></a>
<a id="understand-a-blocked-draft"></a>
<a id="follow-the-review-history"></a>
<a id="reconsider-the-finished-result"></a>
<a id="show-what-a-person-will-see"></a>
<a id="show-what-changed-between-captures"></a>
<a id="notes-on-the-diff"></a>
<a id="when-a-diagram-helps"></a>
<a id="what-a-rollback-undoes"></a>
<a id="see-what-people-said"></a>
<a id="return-points"></a>
<a id="show-whether-it-is-faster-or-slower"></a>
<a id="publish-work-while-a-base-repair-is-pending"></a>
<a id="corrections-after-review"></a>
<a id="keep-the-pr-easy-to-read"></a>
<a id="expect-a-readable-delivery-record"></a>
<a id="change-one-behavior-at-a-time"></a>
<a id="documentation-changes"></a>

For lookup, see [PR record details](reference/pr-record.md),
[usage and cost](reference/usage-and-cost.md), and [feedback and recovery](working-with-shaka.md).
