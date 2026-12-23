# Use T3 Code's review council with Shaka

If you use the separate `council` skill (`/council`) in T3 Code alongside Shaka, the
two reviews play different roles. `/council` gives you fast, parallel feedback from
three flagship providers on design, scope, and code quality. Shaka runs your
repository's configured local adversarial reviewers on a clean committed head and
publishes the commit-bound review record and checkpoint that Shaka's merge checks use.

`/council` is a separate companion skill you install in your agent environment, not a
built-in Shaka feature. Its parallel delegates, scoring, and `## Council review` table
come from that skill and T3 Code.

## How the two reviews complement each other

| | T3 Code review council (`/council`) | Shaka local adversarial review |
| --- | --- | --- |
| **How it runs** | Starts parallel delegates in T3 Code across three providers (for example, Claude, Codex, and Gemini) | Runs the repository's configured CLI reviewers against a clean committed head |
| **What it gives you** | Broad design, scope, and code critique across three providers, with round-by-round scores out of 10 | Commit-bound defect, risk, and nit findings recorded in a ledger and `# Local Adversarial Review` comment |
| **When it helps most** | Stress-testing a plan or tricky diff early, catching blind spots, or breaking a tie across providers | Checking the committed head for regressions, edge cases, contract mismatches, and merge readiness |
| **What Shaka's gates check** | Advisory input only; Shaka does not count council output as review evidence | Checked by Shaka's merge helper according to [review settings](settings.md#reviewrequired) |
| **Where results appear on the PR** | `## Council review` section outside Shaka's managed markers | `# Local Adversarial Review` comment and Shaka's managed PR description |

For exact gate conditions — including clicking **Merge** on GitHub vs agent merges,
`review.required`, and `shaka/evidence` exceptions — see
[review settings](settings.md#reviewrequired) and
[requiring a Shaka checkpoint before merge](settings.md#require-a-shaka-checkpoint-before-merge).

When Shaka updates a PR description, it writes only its managed description region
(`<!-- shaka:begin -->` to `<!-- shaka:end -->`, inserted at the top when a PR does
not have one yet) and, if a checkpoint blocks, a separately marked merge warning above
it. Sections outside Shaka's markers, such as `## Council review`, stay intact.

## Check provider privacy before running `/council`

Shaka's [saved review consent](coding-agents.md#give-consent-once) applies only to
Shaka's own local reviewers and covers only the providers you listed there (often
Anthropic and OpenAI). It does **not** govern `/council`, and Shaka does not check
consent before T3 Code sends content to council delegates (which may include additional
providers such as Google). Before running `/council`, verify which providers T3
Code will call and what checkout files, write access, uncommitted edits, or thread context
those delegates have, and use `/council` only on material you are authorized to share
with every delegate. Keep secrets out of the checkout.

## Choose a workflow

<a id="1-build-and-review-with-council-then-hand-off-to-shaka-finish"></a>

### 1. Build and review with `/council`, then ask for a Shaka polish

Use this when you iterate in T3 Code outside Shaka, run `/council` until real bugs are
fixed, and open a PR with your `## Council review` table labeled with the reviewed commit
SHA. Then ask Shaka to polish the PR without
rewriting your commits or merging:

```text
/shaka polish https://github.com/OWNER/REPO/pull/N with review
```

In Codex, use `$shaka` instead of `/shaka` in the prompts on this page.

Optional changes:

- Omit `with review` to skip Shaka's local adversarial review and publish Shaka's
  description and checkpoint on top of hosted checks (if a
  later agent merge requires review, it will still need a posted Shaka review or a
  waiver). On a writable same-repository PR, a polish can still push an ordinary fix
  commit if a hosted check fails or the polish demonstrates a defect, and then re-run on
  the new head.
- Add `with screenshots` when the PR changes UI that needs visual proof.

Shaka leaves your `## Council review` section intact outside its managed markers. See
[Polish a teammate's PR](working-with-shaka.md#polish-a-teammates-pr) for what a polish
checks and publishes.

#### Pass along findings that the scores leave out

The score table alone can't tell Shaka which bugs the reviewers found.
Include the findings and reviewed commit in your `/shaka polish` request or your
initial task for Shaka in T3. For example, you could add the following.

```text
The council reviewed abc1234. We fixed duplicate emails on double-click.
Reviewers disagreed about whether retries can still send two emails.
Check both on the current commit
```

Shaka summarizes the evidence and any open questions in the PR description.
You can use the feedback without running another council round.

### 2. Use `/council` on a plan or as a tie-breaker

To stress-test a risky design before writing code, start with Shaka's planning-only
mode and run `/council` on the resulting plan before approving implementation:

```text
/shaka Plan https://github.com/OWNER/REPO/issues/N
Planning only
```

After Shaka returns the plan, run `/council` on it in T3 Code, resolve any structural
issues, and reply to Shaka with your approved plan.

If Shaka's configured local reviewers later disagree on a finding, run `/council` to
get a third provider's perspective without changing repository settings:

```text
/council Break the tie between the Claude and Codex findings on this diff. Summarize where all three providers agree and recommend the smallest fix
```

## Practical guidelines

- **Run `/council` before Shaka's adversarial review (except for tie-breakers).** In a
  Shaka-owned task, a meaningful fix committed after Shaka's adversarial review
  triggers fresh validation and pre-push local review on the new head (see
  [review settings](settings.md#reviewrequired) for exceptions). A polish instead pushes
  any fix first, then starts again on the new head, reviewing it only if you asked.
- **Skip `/council` on small, low-risk changes.** Shaka's configured local reviewers
  and post-implementation checkpoint already cover routine fixes. Save three flagship
  delegates for architectural changes, tricky refactors, or high-risk code.
- **Hold the scope line.** Treat council scores as a signal for real bugs and design
  flaws, not a target to chase with speculative abstractions or redundant tests.
