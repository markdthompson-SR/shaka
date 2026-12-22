# Bring Shaka to a team that uses other coding agents

You can roll Shaka out to a team without asking anyone to change coding agents. Developers who
use Pi or another tool keep it. Shaka supplies a review and a record on their PRs. Adopt it in three
stages and move to the next one when the team is ready:

1. **Automatic review:** eligible PRs get a hosted Claude review.
2. **Polish before merge:** a teammate who uses Shaka adds Shaka's description and checkpoint to a
   PR written with another agent.
3. **Require it:** make the `shaka/evidence` status, which checks for Shaka's checkpoint and
   description, required for merge.

A polished PR carries the record a Shaka PR has: what changed and why, how it was checked, its
risk, and a merge recommendation for its newest commit. Reviewers read one format, whatever wrote
the code.

## 1. Review PRs automatically

| Who | Does | Gets |
| --- | --- | --- |
| One maintainer | Adds the workflow and its repository secret | Reviews with no change for anyone |
| Everyone else | Nothing | A Claude review on each eligible PR they open |

Ask your agent:

```text
/shaka Add the hosted Claude review workflow and list claude-review as a CI review job
```

In Codex, use `$shaka` instead of `/shaka`.

This changes how PRs are reviewed, so the agent first asks a few questions, such as whether Shaka
should wait for Claude's report before merging, and recommends an answer to each. It then opens a
PR that adds the workflow and names the `CLAUDE_CODE_OAUTH_TOKEN` repository secret to create.
Create the secret before you merge that PR, or the review job fails on each PR it reviews.

The workflow skips drafts, Dependabot, and PRs from forks, so review those another way. See
[hosted Claude review](settings.md#hosted-claude-review) for which PRs are eligible, when a PR
already reviewed with Shaka gets a shorter pass, and the secret.

<a id="2-finish-prs-before-merge"></a>

## 2. Polish PRs before merge

| Who | Does | Gets |
| --- | --- | --- |
| The author | Optionally adds the `ready-for-shaka` label | Shaka's description, a checkpoint, and any fixes, on the same PR |
| A teammate who uses Shaka | Runs a polish on the open, ready PR | A PR they can judge from its description |

```text
/shaka polish https://github.com/OWNER/REPO/pull/N
```

The agent keeps the author's commits and text. It reads the hosted check results, adds its own
description region, and publishes a checkpoint with a merge recommendation. When it can push to the
PR's branch, it adds any fix as a new commit. Otherwise, as for a PR from a fork, it describes the
fix for the author. It never merges, even under `auto`; a person decides. The label only asks for a
polish; someone still runs the prompt. Search `is:open label:ready-for-shaka` to find those PRs. See
[polish a teammate's PR](working-with-shaka.md#polish-a-teammates-pr) for what a polish adds and
what it leaves out.

<a id="what-a-finish-adds"></a>

### What a polish adds

[Trial PR #1512](https://github.com/shakacode/shaka/pull/1512) stood in for a teammate's PR.

- **Before:** a short body saying the PR stood in for a teammate's PR and linked to a missing file on
  purpose. It had no checkpoint.
- **After:** a description with Summary, Intent, Risk and review, and Verification sections. It
  states that 6 hosted checks passed and links the commit the polish pushed to fix the link. The
  [checkpoint](https://github.com/shakacode/shaka/pull/1512#issuecomment-7447763440) recommends
  Merge at low risk and names its weakest claim.

<a id="3-require-a-finish"></a>

## 3. Require Shaka's checkpoint

| Who | Does | Gets |
| --- | --- | --- |
| One maintainer | Lists the teammates who polish PRs and follows the evidence setup steps | A required status that checks each PR for Shaka's checkpoint and description |
| An author who can write to the repository, on a branch in it, in an emergency | Adds a line such as `Shaka: skip — production outage` to the PR body | A passing `shaka/evidence` status that shows the reason |

Move to this stage once the team has seen polished PRs and agrees the record is worth the wait. A
teammate's polish counts toward `shaka/evidence` only when they are listed under `trusted_users` in
`.agents/shaka/trusted-github-actors.yml` on the default branch, so merge that list before relying
on their polishes. Ask your agent:

```text
/shaka Add the Shaka evidence workflow
```

Then follow the ordered steps in
[require a Shaka checkpoint before merge](settings.md#require-a-shaka-checkpoint-before-merge). They say
when to require the status in your ruleset, and when a merge queue means you should not. That guide
also explains when the status passes and what it does not prove.
