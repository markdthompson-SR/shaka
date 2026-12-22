# Settings reference

<a id="settings"></a>

Start with [Choose your settings](settings-guide.md) for common choices and
prompts you can give your agent. This reference covers each option and its limits.

Settings live in `.agents/shaka/config.yml`. Ask your agent to
[configure the repository](configure-repository.md), or edit the file in a PR.
See [what stays compatible in 1.x](migration.md#what-stays-compatible-in-1x)
before updating Shaka or moving older settings.

Browse [this repository’s configuration](https://github.com/shakacode/shaka/blob/main/.agents/shaka/config.yml) for a
commented example with explicit defaults and repository-specific review choices.
Optional choices without fixed defaults, such as the base branch and local reviewer models, stay commented.
Its [README](https://github.com/shakacode/shaka/blob/main/.agents/shaka/README.md) notes
why its prompts and reviewer count differ from the defaults.

## Which settings apply?

Shaka selects a configuration source for the task. For [tasks that require QA](#mergerequired_labels),
the team’s default-branch settings determine the approval labels, including during a settings preview.

| Repository setup | Settings used |
| --- | --- |
| A settings PR is explicitly selected for this task | The configuration at its selected commit. First-setup previews use Ask. |
| Shared Shaka settings exist on the default branch | The default-branch configuration, including when reviewing a PR that changes it. |
| No shared settings; individual setup is configured | Your local `.agents/shaka/config.yml`, kept out of Git. |

Sources never fill each other's gaps, except that a settings preview cannot remove entries from
[`review.local_excluded_paths`](#reviewlocal_excluded_paths). When the chosen source leaves out a value,
Shaka uses its own default for it, never your individual setting. For example, if
team settings leave out `prose_limits`, PR descriptions use the default limit of
300 words, whatever your individual setup says. Two parts of your personal file are
exceptions: [`pr_description.time_zone`](#pr_descriptiontime_zone), a display choice that
falls back to your file when the repository sets none, and
[`wip.include_checkout_path`](#hide-your-checkout-path-in-every-repository), which can only hide a
checkout path the repository would show.

Shaka keeps no settings in your home directory, with two exceptions about your machine:
the comment allowlist, which adds people and bots whose public comments the agent may read,
and the [machine reviewer list](#choose-reviewers-for-your-machine). Your
[starting point for individual setup](#start-individual-setups-from-your-preferences) also
lives there, but it is not a settings source: setup copies it into a new copy of a
repository once, and tasks read only its time zone and `wip.include_checkout_path`.

Omitted optional values use Shaka's defaults, all listed in
[Shaka's defaults file](https://github.com/shakacode/shaka/blob/main/skills/shaka/config/defaults.yml).
Internal runtime defaults under `runtime` in that file, including the `claude`, `codex`,
and `agy` models for `bin/report-instruction-growth --tokens`
([instruction token counts](architecture.md#put-repeatable-checks-in-code)), are not
repository settings and cannot be set in `.agents/shaka/config.yml`. For example, the
[stall check](working-with-shaka.md#find-agents-that-went-quiet) waits 2 hours, or 6
while checks run; ask for a different number of hours when you run it.
An explicit task choice takes
precedence where an option supports it, such as choosing Ask for one task.
Each option below describes any such override. Individual settings govern
delivery preferences, such as AI reviewers and writing limits; they cannot
disable required merge gates or authorize merging. `shaka merge` uses Shaka's defaults
for the merge settings in your file, except that your [hold labels](#mergehold_labels) add to the
default `hold`.

A settings PR becomes the team's default after it merges into the default branch.
You can also select it for one task before adoption. Local settings do not override
shared settings.

Individual setup honors the same settings as shared setup: reviewers, custom
code-review instructions, checkpoint choices, writing limits, opening checks, and
WIP reporting. [Prompt files](#where-shaka-reads-a-prompt-file) depend on location,
and [`review.local_excluded_paths`](#reviewlocal_excluded_paths) works only in team settings.

## Start individual setups from your preferences

Put the preferences you use everywhere in `~/.agents/shaka/config.yml`. When you start
individual setup in a repository without Shaka settings, the agent shows a proposal that
combines them with the commands and checks it found in that repository. After you
approve it, Shaka writes the result to that copy's `.agents/shaka/config.yml`.

```yaml
version: 1
review:
  local_review_agents:
    - cli: codex
    - cli: claude
prose_limits:
  max_description_words: 250
pr_description:
  opening_check:
    enabled: false
```

The file uses the same keys as a repository's settings, limited to your own
preferences: local reviewers and how often they run, checkpoint and opening-check
reviewers, how PR descriptions read, writing limits, branch names, and WIP reporting.
Setup stops and names the file and key when the file holds anything that describes a
repository instead, such as commands, CI review jobs, merge policy, project guidance,
high-risk areas, a prompt file, or reviewer hints, or when a value is invalid.

- **Read once.** Shaka reads the file only while a new individual setup runs. Editing it
  later changes no repository you already set up; change that copy's
  `.agents/shaka/config.yml` instead. Team settings, task settings, and `shaka seam
  init` never read it. Two parts are exceptions that every PR description update reads:
  [`pr_description.time_zone`](#pr_descriptiontime_zone) and
  [`wip.include_checkout_path`](#hide-your-checkout-path-in-every-repository), which issue start comments read too.
- **Your choices for one repository win.** A reviewer list you give during setup replaces
  the file's list. To set up one repository without the file, ask the agent to skip your
  personal starting point.
- **Reviewer models.** The machine reviewer list still fills a reviewer's model and
  effort at review time. A `model` or `effort` written in this file becomes that
  repository's own value, which the machine list cannot change.

## Preview settings before adopting them

Keep proposed settings in an open PR and try them before making them your team's
defaults. Teammates can select the same PR for their tasks:

Examples use `/shaka`. In Codex, use `$shaka`. See [Coding agents](coding-agents.md)
for other tools.

```text
/shaka <task or issue link>
Use settings from PR #123
```

To switch an existing task:

```text
/shaka Switch this task to settings from PR #123
```

The selected PR supplies the task's configuration, including reviewer choices.
New previews of your first team setup PR keep Ask after the setup PR merges.
With shared setup already in place, the preview supplies the merge preference
and explicit task choices take precedence. GitHub's required checks and approvals
still apply.

The agent records the selected PR and pinned commit on the task's PR. The selection
survives a fresh chat and stays with that task's branch and worktree. Updates require
explicit selection of a newer commit, followed by fresh affected checks and reviews.
Ask the agent to stop the preview to return to ordinary settings.
If an update needs different validation wrappers, start a separate task in a fresh worktree.

A local branch can prepare an experiment; the PR makes its choices visible before
team adoption. Ask to keep that settings PR open if you want to continue experimenting.

## `merge.preference`

**Required.** Values: `ask` or `auto`. Setup defaults to `ask`.

```yaml
merge:
  preference: ask
```

With `ask`, merge the ready PR on GitHub or tell the agent to merge the reviewed
commit. With `auto`, the agent merges after required checks, reviews, and approvals,
subject to the repository's restrictions. Some changes still need your decision.
Shaka uses your account's existing GitHub
permissions; an account that can bypass protection needs no extra Shaka setting.

Set a task's preference with `Use merge policy auto`.
[First-setup previews](#preview-settings-before-adopting-them) use Ask.
This is a task instruction;
editing the PR's settings does not change its own merge authority. Required human
approvals still apply. `Go` starts work; it is not merge consent. Ruby checks
readiness; the agent establishes your task-scoped authority. See
[merge policy](working-with-shaka.md#choose-a-merge-policy).

To choose Auto for one PR that waits under Ask, add the `merge-approved` label on GitHub,
then resume the agent that owns the PR; the label alone does not wake it. The agent merges
once every Auto gate passes, and later pushes keep your choice.

- **Take it back:** remove the label. The agent checks it just before merging, so a removal in
  the last moment may come too late, and a PR already in a merge queue stays queued.
- **Who counts:** the label counts only when the last account to add it has write access. It
  trusts the account, not who clicked, so an agent working under your account could add it;
  only you should.
- **Where it applies:** not to a first-setup preview, a task you told to use Ask, or a PR whose
  base is neither the [`base_branch`](#base_branch) nor the default branch; those stay Ask.

When the agent asks you to approve a merge in a repository without the label, it tries to
create `merge-approved` with a description. If the label is still missing afterward, create it
yourself.

## `merge.required_checks`

**Optional.** CI checks that must pass before Shaka treats a PR as ready, in
addition to any GitHub requires. Use it when GitHub cannot require checks, such as
on a private repository on the GitHub Free plan, or when you want the agent to wait
for a check you have not made a GitHub requirement.

```yaml
merge:
  preference: ask
  required_checks:
    - test
```

Shaka adds this list to the checks GitHub requires on the base branch; a name on
both counts once. Each listed check must appear on the PR and pass. Neutral and skipped
results count as passing, as they do on GitHub. If a listed check never appears,
the PR is blocked, so a renamed job cannot quietly drop out of the gate. Use the
names `gh pr checks` shows: CircleCI, for example, reports one check per workflow,
not per job.

The list governs only what Shaka does. In Ask mode, the agent waits for these checks
before it reports a PR ready and labels it `awaiting-merge-approval`. In `auto` mode,
`shaka merge` refuses to merge until they pass. GitHub does not know about the list, so it
does not stop anyone from clicking merge. Nothing ties a name to a specific
workflow either, so a PR could add a job with a listed name. For protection that
GitHub enforces, use a ruleset or branch protection.

If neither GitHub nor Shaka requires any checks, **Ask** can still hand you the PR.
Merge it on GitHub, or approve the exact commit for the agent to merge after it
explains that no required checks gate it. `auto` needs at least one required check.

## `merge.limits`

**Optional.** Size limits for a merge the agent submits. A PR at a limit still
merges; one past it goes back to you.

```yaml
merge:
  preference: auto
  limits:
    max_changed_files: 29
    max_changed_lines: 999
    max_commits: 9
```

The values above are the defaults. Set any key to a positive integer to change
it; omitted keys keep their default. Changed lines are additions plus deletions.

When a PR is past a limit, or GitHub does not report its size, `merge` refuses
it. The agent then reports the counts and hands the PR back as Ask. To let the
agent merge it, confirm that commit in chat or
[approve it](working-with-shaka.md#find-prs-waiting-on-you). The confirmation
still counts after a clean rebase, or after conflict fixes that change no
behavior; any other new commit needs another confirmation. Required checks,
reviews, and approvals still apply.

`merge` checks the counts and that a confirmation names the commit being
merged. Whether you actually confirmed it is the agent's responsibility; the
[enforcement reference](workflow.md#what-is-enforced) explains the boundary.
Put other project restrictions in `AGENTS.md`.

## `merge.auto_merge_max_risk`

Shaka rejects the former `merge.auto_max_review_floor` and
`pr_description.human_review_floors` settings. Remove them after moving their paths
into [`high_risk_areas`](#high_risk_areas) or [`medium_risk_areas`](#medium_risk_areas).

**Optional. Default: `low`.** The highest [risk](#high_risk_areas) the agent may merge without
your approval. Each level includes the ones below it. It applies whenever the agent merges under
Auto, including a PR you labeled `merge-approved` under `preference: ask`; otherwise you approve
every merge under Ask anyway.

- `low` lets the agent merge only a PR whose checkpoint rates it low risk.
- `medium` lets the agent merge a PR rated low or medium.

```yaml
merge:
  preference: auto
  auto_merge_max_risk: medium
```

There is no `high` setting: high-risk PRs always go to you. So do these, whatever their rating:

- a change in a [high-risk area](#high_risk_areas);
- a change to Shaka's own settings;
- a PR without a checkpoint rating.

To let the agent merge one of them anyway, approve it as you would a PR past
[`merge.limits`](#mergelimits). The agent labels each PR it merges under `auto` `auto-merged`, so you
can review them later ([exceptions](reference/pr-record.md#merge-approval)).

When a rule determines the rating, the checkpoint's **Risk** line names the rule and a matching
file. If the checkpoint includes **What automatic merging would do**, expand it to see additional
reasons automatic merging would hold the PR, such as a hold label or a size limit.
The [QA handoff](#mergerequired_labels) reports pending approval labels.

## `merge.hold_labels`

**Optional. Default: `[hold]`.** Put one of these labels on a PR to stop Shaka from merging it,
whether the repository uses `auto` or you tell the agent to merge.

```yaml
merge:
  preference: auto
  hold_labels: [hold, do-not-merge]
```

`shaka merge` reads the PR's labels again on its last read of the PR before it submits, so a
label added while the agent checks the PR still stops it. The agent then names the label and
hands the PR back to you. No confirmation in chat gets past a hold; remove the label when the PR
may merge. Label names match without regard to case.

With individual setup, your labels add to the default instead of replacing it, because local
settings can add merge gates but never remove one. If your file lists `[do-not-merge]`, both
`hold` and `do-not-merge` stop a merge.

The hold governs only Shaka. GitHub does not know about it, so it does not stop anyone from
clicking merge, and it does not take a PR out of a merge queue it has already joined. While
`preference` is `ask`, **What automatic merging would do** tells you if a hold
label would block a PR the checkpoint recommends merging. Check the PR's labels to see which one applies.

## `merge.required_labels`

**Optional team setting. Default: `[]`.** Choose the approval labels for tasks that require QA.
An empty list uses `qa-approved`. Every required label needs to come from an account with write
access after GitHub records the current PR head.
Shaka reads the label names from the team's default branch, even during a settings preview.

```yaml
merge:
  preference: ask
  required_labels: [qa-approved]
```

Add `qa-required` to the linked issue in GitHub, Linear, Jira, or Shortcut, or include “Require QA on
this pull request” in the initial task prompt. For an existing PR, start with `$shaka PR_URL`.
Include the external issue URL if the PR does not name it, and any QA request. Shaka records the choice in the base repository
under `refs/shaka/qa-required/<PR number>/decision`. The record carries forward through pushes,
description edits, and label changes. Creating it requires repository Contents write access.
The `qa-required` label on a PR has no effect. If GitHub confirms there is no record, the PR
follows the usual merge path. On private repositories, the account needs Contents read access
to check for a record, including on PRs that do not need QA. Shaka pauses merge and handoff,
and does not publish a checkpoint that recommends Merge, when it cannot read a valid record or
confirm that there is none.

During regular delivery, Shaka sets `awaiting-qa` and names the pending labels.
A [polish](working-with-shaka.md#polish-a-teammates-pr) reports pending labels at hand-back and
waits for verified QA before recommending Merge.
A collaborator removes and reapplies an older approval after a new push. Label names match without regard to
case. Hold labels and Shaka's status and merge-consent labels cannot be required approvals.
GitHub identifies the account that applied a label. Have the QA approver apply it from
their own write-access account.

A [hold label](#mergehold_labels) blocks while present. A required label blocks until Shaka
can verify a current approval. Under Ask, the maintainer still merges on GitHub, approves in
chat, or uses [`merge-approved`](#mergepreference) to choose Auto.

Shaka checks GitHub's recorded branch activity and label events. It needs read access to
the head repository. If GitHub reports the push and label in the same second, apply the label
again. If GitHub cannot return activity for the current head, Shaka waits for that evidence.
Shaka verifies QA before it submits a merge or queues the PR. GitHub binds that submission to
the expected commit. Labels, permissions, and branch activity are separate GitHub reads.
GitHub's own merge control and existing queue entries follow GitHub's rules.

## `review.startup_check`

**Optional. Default: true.** Before implementation, Shaka resolves consent and sends
a tiny prompt to each selected local reviewer to check access. Covering standing
consent needs no new question. The probe sends no source code and may consume quota.
Set this to `false` to skip the probe; consent is still resolved early. A passing
probe cannot preapprove a future code transfer.

## `review.required`

**Required.** Values: `meaningful_changes`, `always`, or `none`.

This controls when configured CI review reports are required. Options:

- `meaningful_changes`: every PR except trivial prose, such as a typo fix, and no-op
  changes. Those can skip review with a recorded reason. The agent decides what is
  trivial; Shaka does not check that decision.
- `always`: every PR, including trivial changes. The agent follows this for local
  review too, but `shaka merge` still accepts a waiver reason, described below.
- `none`: no configured CI review backstop, and neither `shaka merge` nor the
  `awaiting-merge-approval` label needs a local review. `shaka description` accepts a
  validation result without a review result, and its settings block says the repository
  does not require review; when
  no review ran, the Validation and review line says so too. A review that ran anyway
  must still match the current commit. Omit `ci_review_jobs` with this setting.

Every value, `none` included, keeps a local review before push. Only trivial prose
and no-op changes may skip it, and not under `always`:

- Use a separate session without the implementation conversation.
- Prefer a different provider and model. If other reviewers are unavailable, the
  current workflow allows the implementation model in a fresh session; with
  [`review.local_excluded_paths`](#reviewlocal_excluded_paths) set, the agent asks you first.
- Address findings before pushing.
- To have several reviewers read each commit, set
  [`review.local_review_count`](#reviewlocal_review_count), or name the providers with
  [`review.provider_coverage`](#reviewprovider_coverage).

![A local review runs before push, configured CI review jobs report after push, and the merge check requires a posted review covering the merged commit before the agent merges.](img/review-layers.svg)

`shaka review run` verifies the reviewer process completed and returned a report
for the expected commit. `shaka review check` validates a supplied report but does
not prove a reviewer process ran.

Before it merges, `shaka merge` checks that the PR has a local review of the
commit being merged. The agent posts the review report as a PR comment, and the
report's last line names the commit and the reviewer:

```text
REVIEWED <commit> BY <cli> [MODEL <model>] PROVIDER <company> EFFORT <effort> FINDINGS <count>
```

For example, `REVIEWED 9a67535… BY claude MODEL claude-opus-5-5 PROVIDER anthropic EFFORT medium FINDINGS 2`.
`MODEL` appears when the reviewer's entry names a model. Reports from earlier releases, which
name the reviewer as `provider/family`, still count. Earlier releases' `merge` refuses the new
line, so update Shaka on every machine that merges, or pass `--review-waiver` there.

`merge` counts only comments from the GitHub account running the merge, and only
when that line ends the comment. Any reviewer counts, including the
implementation model in a fresh session.

A review of an earlier commit still counts in two cases:

- **Updated from the base branch.** Bringing the branch up to date with the base,
  by merge or rebase, keeps the review when there were no conflicts and nothing
  else changed. `merge` checks this with Git in the local checkout: the head must
  match, file for file, what merging the reviewed commit with the new base
  produces. The check runs Git's built-in merge in a temporary repository, so no
  merge driver or script runs and nothing is written to your repository. If Git
  is older than 2.41 or those commits are not in the checkout, `merge` asks for a
  new review or a waiver instead.
- **Ordinary Markdown since.** Every later change is ordinary Markdown. Agent
  instructions are not ordinary Markdown: `AGENTS.md`, `CLAUDE.md`, `GEMINI.md`,
  `SKILL.md`, any other Markdown file whose name starts with `agents`, `claude`,
  `gemini`, or `skill` (such as `AGENTS.override.md` or `CLAUDE.local.md`), and
  files under `.agents/`, `.claude/`, `.cursor/`, `.github/`, or `skills/` need a
  new review.

When Shaka has no bound validation and review results or verified line to keep
for this commit, **Validation and review** uses the same review coverage check.

- **Review of this commit.** The line says the local validation result is unavailable
  and links the published review of the current commit.
- **Review that still covers this commit.** The line says the local validation result is
  unavailable, links the earlier review, and names the reviewed commit and why it still applies.
- **No applicable review.** The line says `UNKNOWN`.

The review report contains its findings. On republish, Shaka keeps a verified
line for the same commit by reading its hidden marker. Older versions wrote the
line at the top of **Evidence and limitations**, where Shaka can still find it.

When no review applies, `merge` stops before merging. A maintainer can record a
waiver reason when review was skipped on purpose, a later commit only fixed nits,
or a CI review covered the commit. The waiver also covers a PR whose
comments GitHub cannot list. With `review.required: none`, `merge` skips this check.

The merge result shows the review it relied on, or the waiver reason, under
`review_evidence`. That records what the posted line says. It does not prove a
reviewer process ran or that its findings were fixed.

When Shaka merges under `auto`, it also stops while the PR's local review reports
findings needing attention. Neither a waiver nor `review.required: none` changes that,
and it also stops when GitHub can't list the comments. Fix the findings, or have a
maintainer accept them so the agent can record that decision.

## `review.ci_review_jobs`

**Required unless `review.required` is `none`.** List the GitHub job names that
produce review reports, such as:

```yaml
review:
  required: meaningful_changes
  ci_review_jobs:
    - claude-review
  ci_review_wait: one
```

The [hosted Claude review](#hosted-claude-review) workflow
Shaka ships produces `claude-review`. The agent reads reports according to
`ci_review_wait`; a green job alone does not prove review completed. GitHub's required merge checks are configured separately.

## Hosted Claude review

Shaka ships a [Claude review workflow](https://github.com/shakacode/shaka/blob/main/skills/shaka/config/claude-code-review.yml)
that reviews PRs opened from branches in your repository, and fits teams where only
some people use Shaka. It skips drafts, Dependabot, and PRs from forks; review those
another way. It reviews pushes from Cursor cloud agents. A push from another GitHub
App fails the review job until you add that app to the workflow's `allowed_bots` line.
When a PR's author already published a Shaka local review of the pushed commit
with Claude among its reviewers, Claude makes a short pass for serious bugs the
local reviewers missed. Every other PR gets a full review, including one only
Codex reviewed locally. Both report only issues Claude can tie to a concrete failure,
so routine pushes stay quiet. Claude's report ends with a line naming the model it says it ran as,
and the job summary lists the models the run actually used. A copy of the workflow taken before
this release cannot read local reviews from current Shaka, so it gives the full review to every PR
reviewed that way; copy the workflow again to restore the short pass.

The agent can offer this during [team setup](configure-repository.md#set-up). For a repository that already uses
Shaka, ask:

```text
/shaka Add the hosted Claude review workflow from
https://github.com/shakacode/shaka/blob/main/skills/shaka/config/claude-code-review.yml
and list claude-review as a CI review job
```

In Codex, use `$shaka` instead of `/shaka`.

The agent adds the workflow and lists the `CLAUDE_CODE_OAUTH_TOKEN` repository
secret you need to create. The workflow waits up to two minutes for the local
review before choosing the full review; edit `LOCAL_REVIEW_WAIT_SECONDS` in it to
change that. Only the PR author's own comment selects the short pass, so another
person's comment cannot weaken review of someone else's PR.

<a id="require-a-shaka-finish-before-merge"></a>

## Require a Shaka checkpoint before merge

Shaka's merge helper checks evidence only when an agent merges, so a person who
clicks Merge on GitHub skips it. To require Shaka's checkpoint and description on every
PR, including PRs written with other coding agents, add the
[evidence workflow](https://github.com/shakacode/shaka/blob/main/skills/shaka/config/shaka-evidence.yml)
and require the `shaka/evidence` status it sets on each PR's newest commit.

The status passes when one of these holds, and otherwise fails with what is
missing:

- The newest counted checkpoint covers the commit and is `ready` or `opted_out`,
  and the PR body holds Shaka's description with no merge-warning banner or open
  **Decisions to make**. A checkpoint is
  [opted out](#checkpoint) when the repository turns checkpoints off or the
  user or trusted instructions skip it for one task.
- The PR's author can write to this repository, the branch is in it, and the body
  has a visible line `Shaka: skip — REASON`. The status repeats the reason.
- The author is exempt. The template exempts `dependabot[bot]`.

Checkpoints count from users listed under `trusted_users` in
`.agents/shaka/trusted-github-actors.yml` on the default branch, and from the PR's
author while the branch is in this repository and they can write here. Bots and
teams do not count.

### Turn it on

Ask your agent:

```text
/shaka Add the Shaka evidence workflow from
https://github.com/shakacode/shaka/blob/main/skills/shaka/config/shaka-evidence.yml
```

In Codex, use `$shaka` instead of `/shaka`.

The agent copies it to `.github/workflows/shaka-evidence.yml` and pins
`SHAKA_REVISION` to the Shaka commit it runs. Update the pin when you update
Shaka. The job runs that copy of Shaka and never runs the PR's code. Then:

1. On a public repository, add a policy under **Settings → Actions → Policies**
   that allows `pull_request_target` and `issue_comment` for that workflow file.
   GitHub blocks every run until you do.
2. Merge the workflow into the default branch. GitHub runs it only from there,
   whatever branch a PR targets.
3. Recheck each open PR by editing its body, so every head has a status.
4. In the default branch's ruleset, require `shaka/evidence` with
   **GitHub Actions** as its source. Skip this on a branch with a merge queue,
   because the workflow does not report on queued commits.

Until step 4 the status blocks no merge on GitHub. Shaka's Auto merges wait for
it once it has reported on the PR's newest commit. It updates when a PR opens or
changes and when a collaborator comments. Edit the PR body to recheck by hand.

### When the status fails

Someone whose checkpoint counts asks their agent on the PR:

```text
/shaka polish https://github.com/OWNER/REPO/pull/NUMBER
```

A contributor from a fork asks a listed teammate. For a PR that Shaka is still
delivering, whose description shows WIP Details, or one that changes Shaka's
settings, use `/shaka` with the PR URL instead.

For an urgent merge, add a line such as `Shaka: skip — production outage` to
the PR body, outside any comment or code block. It counts only when the PR's
author can write here and the branch is in this repository.

### What the check does not prove

The check proves that a checkpoint covers the commit and that the PR body has
Shaka's marked description region, which may be empty or date from an earlier
commit. It does not prove
that the checkpoint was careful. The author or a listed user could post a
checkpoint by hand, and a writer's own PR can carry the skip line, whose reason
stays visible. It also has these limits:

- GitHub keeps one status per commit, so open PRs that share their newest commit
  share it.
- An earlier result stays until a recheck succeeds: after a run that fails or
  never starts, or after you remove someone's write access or delist a user.
- A PR's own workflow job named `shaka/evidence` passes the rule until Shaka
  writes its status. Require approval before workflows from outside contributors
  run, and review changes under `.github/workflows`.

## `review.ci_review_wait`

**Optional. Default: `one`.** Values: `none`, `one`, or `all`.

| Value | Wait before merging |
| --- | --- |
| `none` | No CI review report; local review still applies |
| `one` | At least one configured reviewer reports on the current commit |
| `all` | Every configured reviewer reports on the current commit |

Local review does not waive `one` or `all`. With `review.required: none`, no
configured review jobs apply. GitHub's required checks and approvals apply in
every mode. A task can increase the wait, but cannot lower the repository minimum.

The agent counts verified reports. The merge helper permits optional pending
checks (`UNSTABLE`) for `none` and `one`; `all` requires `CLEAN`.

## `review.local_max_rounds`

**Optional. No default limit.** Set a positive integer to limit the number of distinct
commits reviewed in one local review ledger. For example, `3` allows the initial commit
and two revisions. All reviewers of a commit count together.

If your settings already say `local_max_rounds: 8`, that limit still applies. Remove the
key to let the agent decide when to continue without a round cap. Shaka sets no default
spending limit. Your instructions and provider limits still apply.

Older examples marked eight as the default. An existing review ledger can also
record eight without showing whether you chose it. Shaka keeps that limit until
it validates updated settings. If you have no settings yet, ask your agent to
[configure the repository](configure-repository.md) without a round limit.
To continue on the same ledger, have the agent use the updated `--settings-ref`.
Omitting the key with `--criteria-ref` alone keeps the recorded limit.

The agent compares findings with earlier repairs and names what another review should
verify. If related failures keep returning, the agent uses the independent checkpoint
to reconsider the approach. It can defer optional work and asks you about consequential
tradeoffs. A repair still needs validation and review.

If the cap leaves an unfixed defect, the agent stops before pushing and tells you.
You can reassess the task, split it, or choose to push anyway. An authorized push
publishes a visible **Loop bound reached** section listing unresolved defects,
the rounds in which they appeared, and any that returned after a recorded fix.
It includes a prompt to reassess contradictory requirements, excessive scope,
or impossible constraints. Ruby bounds review rounds; the agent handles your push decision.

If the cap prevents review of a last-round fix, the agent also stops before pushing
and tells you. Publication still refuses that unreviewed fix; reassess the task
before continuing.

You can authorize a bounded continuation for one task while preserving its review history:

```text
Continue this task with at most fifteen review executions in total,
including its eight existing reviews. Keep merge policy ask. Go
```

The total counts reviewer runs, not commits: with two reviewers per commit, each round
uses two. To allow more later, give a larger total; repeating the same one adds nothing.
It applies to this task only, and the PR shows the runs used against it.

## `review.local_review_agents`

**Optional.** Choose which reviewers Shaka tries first. Put a reviewer from a
different provider first to get another perspective on the change. Each reviewer
needs its CLI installed and signed in, or its API credentials on the machine doing the review.

Ask your agent:

> /shaka Prefer Claude for code review.

```yaml
review:
  local_review_agents:
    - cli: claude
      model: claude-opus-5-5
      effort: medium
    - cli: codex
      model: gpt-6-sol
      effort: medium
    - cli: grok
      model: grok-4.7
      effort: medium
```

Shaka prefers a different provider from the one that implemented the change,
then uses list order unless a hint fits the change. These settings choose
the available choices; [`local_review_count`](#reviewlocal_review_count) chooses how
many run, or [`provider_coverage`](#reviewprovider_coverage) names which providers do. Listing three does not require all three to review every change.
Each developer reviews with the listed reviewers their machine has: Shaka skips one
whose CLI is not installed, or DeepSeek when `OPENROUTER_API_KEY` is not set. A
[fallback](#choose-reviewers-for-your-machine) from the machine can take its slot. When the
round still falls short, the agent names the missing reviewers with setup steps, once per
session. When none can run, a fresh session of the model that wrote the change reviews it; with
[`review.local_excluded_paths`](#reviewlocal_excluded_paths) set, the agent asks you first.

Name each reviewer by its `cli`, and Shaka knows the provider and model family it
runs. Entries written with `provider` and `model_family` instead, as earlier
releases required, keep working. An entry may also give either of those beside
`cli`; `shaka seam check` refuses one that names a different provider or family.

To compare models, list one CLI more than once with a different `model` in each entry.
Each entry is its own reviewer: Shaka selects, runs, records, and counts them separately,
and the review comment names each as `cli/model`, such as `claude/claude-sonnet-5-5`.
An entry without a `model` is a separate reviewer too, not a stand-in for every model.
Entries that differ only in letter case or `effort` are one reviewer, and `shaka seam check`
refuses them; to run one reviewer at another effort, ask your agent for that effort in the task.
A reviewer's `model` becomes part of its name in review comments, so it must be letters and digits
joined by `.`, `:`, `/`, `+`, `-`, or a single `_`, optionally ending in a bracketed suffix, such as
`claude-opus-5-5` or `claude-opus-5-5[1m]`.

```yaml
review:
  local_review_agents:
    - cli: claude
      model: claude-sonnet-5-5
      hint: Documentation and small fixes
    - cli: claude
      model: claude-opus-5-5
      hint: Changes to review policy or data migrations
```

Use an optional `hint` to tell your agent when to prefer a reviewer. Write one
nonblank line of plain text up to 200 characters. An entry without a hint suits
any change. Your agent weighs the files and risks against the hints among eligible
reviewers. For example, it can choose Opus for a migration even though Sonnet
comes first. Hints leave the provider preference, coverage and count in place.

`shaka reviewer` shows the hints. When a hint guides the choice, the review
comment quotes it beside that reviewer's report. Keep team hints suitable for
publication. Shaka withholds the text from private settings and local previews.

### Model and effort values

Use these values for Shaka's supported local reviewers:

| Reviewer | `cli` | Same as `provider` and `model_family` | Effort values Shaka recognizes |
| --- | --- | --- | --- |
| Claude Code | `claude` | `anthropic`, `claude` | `low`, `medium`, `high`, `xhigh`, `max` |
| Codex | `codex` | `openai`, `codex` | `low`, `medium`, `high`, `xhigh` |
| Gemini via Antigravity CLI | `agy` | `google`, `gemini` | `low`, `medium`, `high`, `xhigh`, `max` |
| Grok | `grok` | `xai`, `grok` | `low`, `medium`, `high` |
| DeepSeek via OpenRouter API | `openrouter` | `deepseek`, `openrouter` | `low`, `high`, `max` |
| OpenCode | `opencode` | the model's company or `opencode`, `opencode` | the model's variant names |

OpenCode reaches models from several companies, so an OpenCode entry always names its
`model` the way OpenCode does, as `ROUTE/MODEL` with non-empty segments, and Shaka derives
the provider from the name after the last `/`. `anthropic/claude-opus-5-5` and
`github-copilot/claude-opus-5-5` are both Anthropic's model: the first reaches it directly,
the second through GitHub Copilot. Shaka maps model names starting `claude-` (`anthropic`),
`gpt-` (`openai`), `gemini-` (`google`), `grok-` (`xai`), `deepseek-` (`deepseek`), and
`muse-` (`meta`). Any other valid `ROUTE/MODEL`, such as `opencode/big-pickle` or
`opencode-go/beam-contributor`, uses fallback provider `opencode`: it counts as a different
provider from named companies such as `anthropic` or `openai`, and as the same provider as
another unrecognized OpenCode model. Shaka cannot verify who trained an unrecognized model,
so it never satisfies [`provider_coverage`](#reviewprovider_coverage) for a named company.
An explicit `provider` in YAML must still match the derived provider, and review consent
still names the OpenCode route when it differs from the provider.

```yaml
- cli: opencode
  model: anthropic/claude-opus-5-5
  effort: high
```

Shaka launches it as `--model anthropic/claude-opus-5-5#high`: `effort` becomes the OpenCode
variant, so write it there and never as `#` in `model`. Variant names differ by model;
OpenCode refuses one it does not know, and the review reports that failure. The reviewer is named
`opencode/anthropic/claude-opus-5-5`.

Shaka runs OpenCode with its own private server, without your global or project
configuration, and with every tool denied except reading files in an export of the reviewed
commit. Sign in with `opencode auth login`: those credentials still load, but providers you
defined only in your global `opencode.json` do not. A system-wide OpenCode configuration
that an administrator installs, in `/etc/opencode` or `/Library/Application Support/opencode`,
still loads and can loosen these limits, and MCP servers from integrations saved in OpenCode
itself may still start, with their tools denied. Tested with OpenCode 2.1.0.

DeepSeek is an optional reviewer alongside your existing reviewers. Add this entry to your trusted
reviewer list when you want Shaka to send the prompt and diff to OpenRouter and
its selected upstream provider. Start with low effort; high-effort trials on a
large diff sometimes consumed the completion budget without returning a report.

```yaml
- cli: openrouter
  model: deepseek/deepseek-v4.1-flash
  effort: low
```

Set `OPENROUTER_API_KEY` in the review process environment; keep it out of repository
files. If you load keys on demand, for example from your keychain, say so in your personal
agent instructions: agents often start a fresh shell for each command, so the loader must run
in the same command as the review. No separate reviewer CLI is needed. The adapter supports only this explicit
[OpenRouter model](https://openrouter.ai/deepseek/deepseek-v4.1-flash); it refuses other
models and unsupported effort values before sending a request. Omitted effort uses
the provider default and remains UNKNOWN in Shaka's attestation.

Account settings govern provider routing and data policies. Shaka does not enforce
a provider allowlist or zero data retention. Before using private code, confirm
that your account's provider and privacy policies permit every possible recipient.
Keep your existing review checks while evaluating this optional reviewer; quality,
completion and savings remain unproved across workloads.

This reviewer receives the supplied diff and trusted criteria, with no tools or
filesystem access. It cannot inspect unchanged callers or execute tests. Reports
retain that coverage limit. Requests use the review timeout, make no automatic
retry or model substitution, and reject malformed, truncated or unattested output.
Existing reviewers and merge preferences remain unchanged.

OpenRouter's response records token counts and account cost; missing usage stays
UNKNOWN. See [usage and cost](reference/usage-and-cost.md) for how to interpret
the PR's reported cost and coverage.

Choose a `model` available to that reviewer. The CLI example names above are
examples, not a closed list: newer names can run with a warning. Model names
cannot contain spaces. Effort names use lowercase.

Claude and Gemini accept only their listed effort values in Shaka. Codex and Grok values
outside the table produce a warning and still reach the CLI, which decides
whether they are supported.

Set `model` and `effort` to control review cost. Omit either to use the reviewer's
default for that setting; Grok requires a model from the configuration or the
task, and OpenCode requires one in its entry. A task can request a different model or effort for one review. Without a
reviewer list, Shaka uses a [fallback](#choose-reviewers-for-your-machine) from the machine
when one exists, and otherwise a fresh review context with the model that implemented
the change.

### Use these settings from Cursor

The same repository settings apply when you work in
[Cursor](coding-agents.md). In a Cursor Agent chat, ask:

> /shaka Configure local reviews to prefer Grok 4.7 at medium effort, with
> Claude at medium effort as the next choice.

Cursor is the coding host. Reviewer entries identify the model provider and
reviewer CLI, so use `xai` / `grok` for Grok, including when your implementation
was written in Cursor. Shaka's local review runner supports the CLIs and the
OpenRouter API adapter in the table. When you use Cursor, choose a reviewer
from that list.

### Understand a reviewer warning

For these reviewers, Shaka flags unfamiliar model and effort names and likely
typos. You'll see the warning in the repository health check and
a **Reviewer settings** notice on the published local review. Check the spelling
and confirm that the model and effort are available to your reviewer. Shaka
keeps your chosen model; it does not substitute another one.

Most warnings allow the review to run. An unsupported Claude or Gemini effort stops it;
choose one of its listed effort values to continue.

Put project-specific review criteria in `AGENTS.md`. To check that your AI accounts
can run the chosen reviewers, ask `/shaka Probe this project's configured reviewers.`
To choose how many hosted review reports to wait for, use
[`review.ci_review_wait`](#reviewci_review_wait).

### Add a second reviewer

A review from the provider that wrote the change shares its blind spots. When the
published review shows a **Reviewer fallback** notice, no listed reviewer from another
provider could run on that machine. Install one of the listed CLIs and sign in once
with the account that should pay for reviews:

- Codex: follow the [official CLI installation](https://github.com/openai/codex),
  then run `codex login`.
- Claude Code: follow the [official setup](https://code.claude.com/docs/en/setup),
  then run `claude` and sign in. Keep the
  normal sign-in; Shaka does not use `--bare`, which ignores it.
- Grok: follow the [Grok Build setup](https://docs.x.ai/build/overview), then run
  `grok` and sign in. Shaka looks for `grok`; another program named `agent` is
  not evidence of an installed Grok reviewer.
- Gemini (Antigravity): follow the [Antigravity setup](https://antigravity.google/docs/get-started),
  then run `agy` and sign in. Shaka runs `agy` with shell, write, MCP, and URL actions denied
  and a default 600-second review timeout (file reads are not confined to the commit export).
- OpenCode: follow the [OpenCode docs](https://opencode.ai/docs/), then run
  `opencode auth login` for the route your entry's model uses.

Then list that provider in `local_review_agents`. The next review picks it, and the
published review names it in its summary table instead of the fallback notice.
When you set up Shaka with the CLI already installed, the agent offers it and
records your choice, so no edit is needed.

### Choose reviewers for your machine

Machines and cloud environments have different CLIs and models, so a repository cannot
list every reviewer you might run. List the reviewers your machine has in
`~/.agents/shaka/local-reviewers.yml`. One file serves every repository:

```yaml
version: 1
reviewers:
  - cli: claude
    model: claude-opus-5-5
    effort: high
  - cli: grok
    model: grok-4.7
```

Name each reviewer by `cli`, as in [`local_review_agents`](#reviewlocal_review_agents), or
by the older `provider` and `model_family` pair. In each repository, an entry either fills
in a listed reviewer's settings or adds a fallback reviewer.

**Fill in settings.** A machine entry matches a repository entry for the same CLI unless
both name a model and the models differ (case does not matter). A model you name for one
task counts as the repository's here. In the example, a repository entry for `claude` with
no model, or with `claude-opus-5-5`, matches the first entry. A matching entry's `model` or
`effort` applies only where the repository leaves that reviewer's value unset, and a model
or effort you name for one task wins over both. When more than one entry matches, the
first in the file applies.

**Add a fallback.** An entry no repository entry matches is a fallback: a CLI the repository
does not list, such as `grok` for a repository that lists only Claude and Codex, or another
model of a listed CLI, such as `codex` with `gpt-6-astra` beside a repository entry for
`gpt-6.2-sol`. The repository's reviewers run first. A fallback takes a slot only when they
cannot fill the round: a CLI is missing, a review failed in a way that marks its reviewer
unavailable, the round needs more reviewers than the repository lists, or no runnable repository
reviewer covers a provider. A runnable repository reviewer always keeps its slot.
[`local_review_count`](#reviewlocal_review_count), [`provider_coverage`](#reviewprovider_coverage),
and the preference for a provider that did not write the change then apply to the combined
list, so a `grok` fallback covers `xai`. Listing an entry is your choice of that reviewer, so a
fallback for another model of a listed CLI may run after your account refuses the repository's
model. An entry is a fallback only when:

- Shaka has an adapter for its CLI.
- Its run accepts its model and effort.
- `provider_coverage` is unset or names its provider.

Whether the CLI is installed is checked separately, each time a round is chosen.

Values from this file get no special hiding. The published review names a fallback like
any reviewer, with the effort the run used and the model its usage reports, and anyone who
can read the pull request sees them.

`shaka doctor` lists every reviewer the repository configures that your machine lacks,
with setup steps, each time it runs, except reviewers `provider_coverage` leaves out. It also
names your fallbacks, says why any other entry is not one, and lists a fallback whose CLI is
missing. During a task, the agent mentions missing reviewers only when your machine cannot
run as many as the round needs, and then once per session. If the file is malformed, `shaka doctor`
names it and local reviews refuse to start until you fix it. They also refuse a file that resolves
inside the repository being reviewed, because a branch must not choose its own reviewers. For a cloud environment,
[write the file from its setup script](cloud-sessions.md#reviewers-in-the-cloud).

### Run Codex reviews in a container

On Linux, Codex's read-only sandbox needs unprivileged user namespaces. A container
without them, such as a default Docker container, fails every command the Codex
reviewer tries with `bwrap: No permissions to create a new namespace`. The reviewer
still answers from the diff in its prompt, so it reads no callers, tests, or
configuration. With [`review.local_excluded_paths`](#reviewlocal_excluded_paths) set,
a failed sandbox check stops the review before launch instead. **Code Review** names
the reviewer on the Setup gaps line when
the review records the sandbox failure. A description backed by current
results also shows that warning under [Verification](reference/pr-record.md#verification-results).

Run Codex reviews where its sandbox can start, such as on the host instead of in the
container.

## `review.local_review_count`

**Optional. Default: 1.** How many reviewers from `local_review_agents`, or
[fallbacks](#choose-reviewers-for-your-machine) when those cannot fill the round, read each
commit before its findings are fixed. To name which providers review instead, use
[`provider_coverage`](#reviewprovider_coverage); the two cannot both be set. With more than one reviewer, the agent starts
those reviews concurrently.
The helper refuses to record findings while a started review is still running.
The agent combines their findings so a problem two reviewers found is fixed once.

Claude implements, and Codex and a fresh Claude session both review:

```yaml
review:
  required: meaningful_changes
  ci_review_jobs: [claude-review]
  local_review_count: 2
  local_review_agents:
    - cli: claude
    - cli: codex
```

The first reviewer comes from a provider that did not write the change whenever one
can run, here Codex. The others follow any matching [hint](#reviewlocal_review_agents) and
then list order, so without hints the second is Claude in a fresh session, without the
implementation conversation. If Codex had written the
change, the order would be Claude, then Codex. When the agent finds a reviewer's CLI
missing or signed out, fewer reviewers read that commit unless a
[fallback](#choose-reviewers-for-your-machine) takes its place, and from the next commit the next
listed reviewer takes its place. **Code Review** says how many of the configured
reviewers completed when the review records include the policy. The PR
description also shows this count when it includes current validation and
review results.

Each extra reviewer adds cost and may increase elapsed time. The PR's
review comment shows every reviewer's rounds, and one review of the final commit is
enough for `shaka merge`. A task can ask for a different number, which wins for that
task.

## `review.provider_coverage`

**Optional. Default: none.** Name the providers whose reviewers read every commit. Shaka runs
one available reviewer per listed provider. Within each provider, a matching
[hint](#reviewlocal_review_agents) can take precedence over list order; if none from the
repository list works on the machine, a [fallback](#choose-reviewers-for-your-machine) from
that provider takes its place. A provider that did not write the change
goes first. This replaces [`local_review_count`](#reviewlocal_review_count), so set one or
the other.

Ask your agent:

> /shaka Have Claude and Codex review every commit.

```yaml
review:
  local_review_agents:
    - cli: claude
    - cli: codex
  provider_coverage: [anthropic, openai]
```

When Claude writes the change, Codex reviews it, then a fresh Claude session. Reviewers listed
in `local_review_agents` from other providers run only when a task asks for one by name.
Shaka does not warn when one of them is not set up on your machine; `shaka doctor` lists it as
optional. A machine entry from another provider is not a
[fallback](#choose-reviewers-for-your-machine) in that repository.

**Code Review** names missing providers when the review records or reviewer
selection include the configured providers. The selection can also supply a
reason for the gap. A description with current check results names the missing
provider under [Verification](reference/pr-record.md#verification-results).
Shaka does not substitute another provider, and the gap never blocks merging.
Writing the change does not count as reviewing it.

To pay for one local review instead, leave this unset and set `local_review_count: 1`. With
the [hosted Claude review](#hosted-claude-review), a PR that only
Codex reviewed locally still gets a full Claude review on GitHub.

## `review.custom_instructions_file`

**Optional. Default: `.agents/shaka/instructions/review.md`.** Add your own rules to the
local code review without copying Shaka's prompt. Write them in that file. Shaka's
[review instructions](https://github.com/shakacode/shaka/blob/main/skills/shaka/config/review-prompt.md) still apply in full; the
reviewer reads them, then your `AGENTS.md` files, then your file. For example:

```markdown
Check that every new setting has a test.
```

When your file conflicts with Shaka's instructions or your `AGENTS.md` criteria, the
reviewer follows your file. Shaka tells the reviewer that your file cannot relax its
safety rules, the finding classes, or the attestation line. Shaka checks the attestation;
the reviewer is trusted with the rest. See Shaka's own
[review instructions](https://github.com/shakacode/shaka/blob/main/.agents/shaka/instructions/review.md).

To keep the file elsewhere, name it with a path relative to the repository root. A named
file must exist; at the default path, a missing or empty file adds nothing. When the
settings name another path but a file still sits at the default, `seam check` and `doctor`
say it is ignored. The [checkpoint](#checkpoint) works the same way.

## `review.replacement_prompt_file`

**Optional. Default: Shaka's [review instructions](https://github.com/shakacode/shaka/blob/main/skills/shaka/config/review-prompt.md).**
A Markdown file in your repository that replaces what the local reviewer looks for
and how it reports. Prefer [custom instructions](#reviewcustom_instructions_file); replace
only to remove one of Shaka's rules, and copy the default to start.

```yaml
review:
  required: meaningful_changes
  ci_review_jobs: [claude-review]
  replacement_prompt_file: .agents/review-prompt.md
  local_review_agents:
    - cli: codex
      replacement_prompt_file: .agents/review-prompt-codex.md
    - cli: claude
```

To give one review agent different instructions, set `replacement_prompt_file` on that
agent's entry in `local_review_agents`. It replaces `review.replacement_prompt_file` when that
agent reviews. Here Codex reviews with `.agents/review-prompt-codex.md`, and Claude,
which has no `replacement_prompt_file` on its entry, uses `.agents/review-prompt.md`.

### Where Shaka reads a prompt file

The [configuration source](#which-settings-apply) determines which `replacement_prompt_file`
and `custom_instructions_file` settings apply. This rule covers code-review, checkpoint, and
opening prompts, custom instructions files, and [project guidance](#project_guidance) files.
A settings preview reads each prompt at its selected commit. Without a preview:

- **Shared team settings:** commit the prompt with the settings PR. Shaka uses
  the version on the default branch, so a PR cannot rewrite its own review rules.
- **Individual setup:** put the prompt in `.agents/shaka/`, alongside your local
  settings. For example, `.agents/shaka/review.md` stays out of commits and applies to
  your task. A symlink cannot point outside that directory.
- **A prompt elsewhere in the repository:** Shaka reads the default-branch
  version, even during individual setup. A file that exists only on your feature
  branch cannot supply instructions.

Without a configured prompt, the reviewer uses Shaka's default instructions.

Settings validation fails when a configured file is missing, empty, larger than
100 KB, or not UTF-8. Replacement prompts keep the rules that identify the reviewed
commit and prevent edits. See [what Shaka enforces](workflow.md#what-is-enforced).

The file configures local reviews. A CI review job gets its prompt from its own
workflow; to give it the same instructions, have the workflow read this file.

## `review.local_excluded_paths`

**Optional. Default: none.** Name tracked files, such as committed credentials, that local
code reviewers and the [checkpoint](#checkpoint) must never receive:

```yaml
review:
  local_excluded_paths:
    - config/credentials.yml
    - deploy/keys
```

Each entry is an exact path from the repository root, spelled as Git prints it. A directory
covers every file in it. Wildcards are refused.

Shaka leaves these files out of the diff, the prompt, and the copy of the commit the reviewer
reads. The reviewer gets no path to your checkout. When a change edits an excluded file, the
review and checkpoint comments name the entry that covers it, so you know to check the file
yourself. They also name an entry that matches no tracked file, because a misspelled path
protects nothing.

Shaka reads the list only from team settings at the default-branch commit your agent supplies, so a
branch cannot shorten it. Shaka does not check that the commit is on the default branch.
A settings preview can add entries but not remove them. Individual settings cannot hold the list:
a review stops when yours names it.

| Reviewer | What keeps the files out |
| --- | --- |
| `claude` | Its only tools read files, and Claude Code limits them to the copy. |
| `codex` | A Codex permission profile lets commands read only the copy and basic system files. Before each review, Shaka checks that the installed Codex can open the copy but not your checkout, its Git data, or its other worktrees. |
| `openrouter` | It has no file access and receives only the prompt (code reviews only; checkpoints support `anthropic/claude` or `openai/codex`). |
| `grok`, `agy`, `opencode`, or any other | Nothing Shaka can confirm, so the review stops before it starts. |

The review also stops before it starts when:

- Codex fails its check. Update the Codex CLI, or use Claude.
- Codex keeps its sign-in somewhere other than an `auth.json` file, such as the system keychain.
  It would then start from your own Codex home and load instructions Shaka does not check.
- The change renames or copies a file across an excluded path in a way Git detects, puts an
  excluded file's exact contents at another path, or adds a file that closely resembles an
  excluded one from before the change. Either would show the contents under another name.
- An excluded file also supplies review instructions, such as `AGENTS.md`, directly or
  through a link.

The setting works on paths, not contents. These can still reveal an excluded value:

- another file that holds it, including one this change pastes it into, or an excluded file
  that is edited and moved onto an existing tracked file
- the file a tracked link points to, when you exclude only the link
- a PR description, checkpoint evidence, or review finding that quotes it
- a hosted review, your coding agent itself, or a review in a fresh session of that agent
- the [opening check](#pr_descriptionopening_check), which sends no repository files but runs
  Codex without this limit

Excluding a file does not make a committed credential safe. Replace it and move it out of Git
when you can. Update Shaka for every teammate before relying on this setting: older versions
refuse unknown settings during seam checks, but an older direct `review run` or checkpoint
ignores the key.

## `checkpoint`

**Optional.** Choose who evaluates the result at the **checkpoint**:
whether it solves the intended problem, earns its maintenance cost, and what to do
next. This differs from the code walkthrough explaining the implementation.
With no settings, Shaka invokes Codex (`gpt-6.1-sol`) at medium effort using its
built-in prompt.

For example, to ask Claude Sonnet to reconsider each finished change with your
project's audience in mind:

```yaml
checkpoint:
  reviewer: anthropic/claude
  model: sonnet
  effort: high
```

Repository choices come from the [configuration source](#which-settings-apply),
and prompt files from [where Shaka reads prompt files](#where-shaka-reads-a-prompt-file).
A task's explicit choices take precedence. See
[the checkpoint](reference/pr-record.md#checkpoint)
for what the checkpoint means for your merge decision.

The checkpoint also rates the PR's risk as low, medium, or high, raised to high inside a
[high-risk area](#high_risk_areas), and offers review guidance for the rating. To
change the rating, see [Change how risk is rated](#change-how-risk-is-rated).

The PR records the conclusion, reasons, execution settings, and available native
usage. A failed invocation stays incomplete. “Do not merge”, unresolved substantive
concerns, and “Simplify/reframe” (unless the maintainer explicitly overrides it and
accepts every listed concern, as described in
[the PR record guide](reference/pr-record.md#checkpoint)) block readiness and `auto`;
green technical checks and changed settings do not clear them. Earlier executions stay visible on the PR.
Setting `enabled: false` in the selected configuration opts out and
requires a visible note. Individual setup applies these choices too. Final
preparation accepts an individual opt-out only after its note is published on the PR.

See [checkpoint terms and current report labels](reference/pr-record.md#checkpoint).
The current automated gate concerns pre-merge readiness; these terms do not add
an approval step or a general outer-loop mechanism.

Ruby validates settings, execution outcome, report shape, and head binding.
The AI reviewer assesses whether the change solves the problem and is worth
maintaining. The task owner supplies the original problem and evidence, resolves
concerns, and establishes merge readiness. Final merge preparation
requires a report for the current commit with no unresolved concerns, counting a concern
you [accepted](reference/pr-record.md#checkpoint) as resolved, or an explicit opt-out.

### Add your own checkpoint questions

Write them in `.agents/shaka/instructions/checkpoint.md`. Shaka's
[built-in checkpoint prompt](https://github.com/shakacode/shaka/blob/main/skills/shaka/config/post-implementation-prompt.md)
still applies in full. The reviewer reads it, then your `AGENTS.md` files, then your
file. For example:

```markdown
Ask whether the change adds a step maintainers must remember.
```

When your file conflicts with a built-in question or your `AGENTS.md` criteria, the
reviewer follows your file.
Shaka tells the reviewer that your file cannot relax its safety rules, change the
report format, or lower a [risk rating](#change-how-risk-is-rated). Shaka checks the
report's format; the reviewer is trusted to keep the other rules.

That path is the default of `checkpoint.custom_instructions_file`. To keep the file elsewhere,
name it with a path relative to the repository root:

```yaml
checkpoint:
  custom_instructions_file: docs/review/checkpoint.md
```

| `custom_instructions_file` | File | Result |
| --- | --- | --- |
| Not set | Missing or empty at the default path | No added questions |
| Not set | Present at the default path | The file is added |
| Set | Missing or empty | Settings validation fails |
| Set to another path | Also present at the default path | The named file is added; `seam check` and `doctor` warn that the default one is ignored |

To remove a built-in question instead, set `checkpoint.replacement_prompt_file` to a copy
of the built-in prompt without that question. You then keep that copy in step with
Shaka's changes. The copy replaces the whole built-in prompt, including its guidance on
what to report. Shaka's rules, report format, and rubrics for verification and
[risk](#change-how-risk-is-rated) still apply.

## `high_risk_areas`

**Optional. Default: the areas below.** The checkpoint rates each PR's risk as low,
medium, or high by what a mistake would reach and whether a revert undoes it. A change
in a high-risk area always counts as high, whatever the reviewer rates it, because the
reviewer reads a diff and description that the PR's author controls.

| Area | Default paths |
| --- | --- |
| `database` | migrations, `db/schema.rb`, `db/structure.sql`, SQL files, Prisma schemas |
| `persistence` | database, storage, cache, Redis, and Sidekiq configuration |
| `infrastructure` | Terraform, `infra/`, `k8s/`, Helm charts, Dockerfiles, Compose files, Control Plane and Fly configuration |
| `ci_and_trust` | GitHub workflows and actions, `CODEOWNERS` |
| `security` | a file or folder named for auth, OAuth, authentication, authorization, permissions, secrets, or credentials, alone or joined by `_` or `-`, such as `auth_controller.rb` or `oauth/` |
| `shaka` | `.agents/shaka/` and `.agents/shaka.md`, which count here even if you turn the area off |

[`defaults.yml`](../skills/shaka/config/defaults.yml) lists the exact patterns. A list
you set for an area replaces that area's patterns, and `[]` turns it off. A new name adds
an area:

```yaml
high_risk_areas:
  database: [db/migrate/**/*, db/schema.rb]
  billing: [app/billing/**/*]
```

What each rating asks:

| Risk | What it asks |
| --- | --- |
| Low | Meant for auto-merge, with a later audit. |
| Medium | Meant for a person to merge after a skim of the description, the reasons, and the verification, then of only the files the reasons name. |
| High or unknown | Meant for a person to merge after a careful review that starts with whether the verification proves the change works. |

[`merge.auto_merge_max_risk`](#mergeauto_merge_max_risk) sets which ratings the agent may merge under
`auto`; by default only low. Without a trusted settings commit, merge and the rating use the default level and
areas.

### Change how risk is rated

You can raise a PR's risk rating in two ways. No setting lowers a rating below the
reviewer's.

- Risk areas. List paths in a [high-risk](#high_risk_areas) or
  [medium-risk area](#medium_risk_areas). After the reviewer rates, Shaka's code raises
  the rating of a change to those paths.
- Rating guidance, for a rule that paths cannot express. Write it in your
  [checkpoint instructions file](#add-your-own-checkpoint-questions), for example:

  ```markdown
  Rate a change to a public API response as at least medium.
  ```

  Shaka's [risk rubric](https://github.com/shakacode/shaka/blob/main/skills/shaka/config/post-implementation-risk.md) tells the
  reviewer that guidance may raise a rating but never lower one. The same holds for
  guidance in `AGENTS.md` or a replacement prompt. Shaka does not check the reviewer's
  rating against your guidance.

Shaka also counts a PR as high when the reviewer rates it `unknown`, when GitHub cannot
list its changed files, when it changes Shaka's own settings, or when no checkpoint rated
its head, as with `checkpoint.enabled: false`.
[`merge.auto_merge_max_risk`](#mergeauto_merge_max_risk) sets which ratings the agent may
merge, and [`merge.limits`](#mergelimits) sends larger PRs to a person. To see the rubric
and your file in the order the reviewer reads them, ask
`/shaka Show what my checkpoint reviewer receives.` To ask for a way to lower ratings,
[open a feature request](https://github.com/shakacode/shaka/issues/new/choose).

## `medium_risk_areas`

**Optional. Default: the area below.** A change in a medium-risk area counts as at least
medium risk: a reviewer's low rating is raised to medium, so under the default
[`merge.auto_merge_max_risk`](#mergeauto_merge_max_risk) of `low` a person skims the PR
before it merges. A high rating, or a change in a [high-risk area](#high_risk_areas), stays high.

| Area | Default paths |
| --- | --- |
| `agent_instructions` | `AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, and `SKILL.md` anywhere, `.claude/`, `.cursor/`, `.gemini/` |

Lists work as in `high_risk_areas`: a list you set for an area replaces its patterns, `[]`
turns it off, and a new name adds an area:

```yaml
medium_risk_areas:
  prompts: [prompts/**/*]
```

## `project_guidance`

**Optional. Default: none.** Markdown files with your repository's own requirements,
which the agent reads at the moment they apply instead of carrying them through every task.

```yaml
project_guidance:
  pr_evidence: .agents/shaka/pr-evidence.md
  merge_readiness: .agents/shaka/merge-readiness.md
  walkthrough: .agents/shaka/walkthrough.md
```

- `pr_evidence`: read before the agent writes the PR description. For example, a
  library can ask for a compatibility run against its oldest supported version, and
  the agent reports that run in the description's verification. Shaka also shows the
  guide to the agent each time it publishes the description, so a skipped read still
  surfaces it. A risk record the guide asks for, such as your own risk classes, appears
  folded under the description's [Risk and review](reference/pr-record.md#risk-and-review).
- `merge_readiness`: read before the [checkpoint](reference/pr-record.md#checkpoint).
  For example, a data service can require a confirmed backfill plan. The agent lists
  each requirement and its status, and an unmet one blocks the merge-ready claim.
  Write standing rules for every PR here; a task's own acceptance criteria stay in
  its issue or spec.
- `walkthrough`: read before the agent writes the code walkthrough. For example, a
  Rails app can ask every walkthrough that adds a migration to say whether it locks
  a large table and how to roll it back. The guide adds to Shaka's own walkthrough
  rules, such as opening with the behavior that changed; it does not replace them.

With `pr_evidence` set, the agent also fills your pull request template. A marker line in
the template can set where Shaka's own sections appear. You can point `pr_evidence` at
the template itself. [Use your pull request template](pr-template.md) explains both.

Put anything a command can check in your [validate script](#standard-command-scripts)
or CI, where a failure stops the PR. Use the guides to tell the agent what to
look for when judging a preview or making another judgment call. The agent
reports those judgments. The validation script verifies automated checks.

Set any of them. Shaka reads the guides and the template from
[the same place as prompt files](#where-shaka-reads-a-prompt-file), with the same file checks,
so a PR cannot rewrite the requirements it is judged by. A PR that edits them is judged
by the version already merged. Changing them makes earlier validation and review results
for a PR out of date.

The guides add requirements for the agent to follow; Shaka does not check them itself.
The agent is told to ignore any guide text that would relax reviews, required checks, or
[merge preference](#mergepreference); those stay enforced as before.

### Example: Shaka's own PR evidence guide

Shaka's repository has one rule only it needs. When a PR changes how Shaka renders a PR
description, walkthrough, review comment, or checkpoint, the agent republishes that text
on the same PR with the PR's code, so the maintainer reviews the real result.

Each usual home was a worse fit:

- **Shaka's own workflow:** few projects render PR text, so others would carry a rule
  they never use.
- **`AGENTS.md`:** agents read it in every session, and most sessions never touch rendering.
- **The validate script:** a command cannot judge whether a new layout reads well.

That left the PR evidence guide, which agents read just before writing the description:

```yaml
project_guidance:
  pr_evidence: .agents/shaka/pr-evidence.md
```

[The guide](https://github.com/shakacode/shaka/blob/main/.agents/shaka/pr-evidence.md)
has a shape worth copying. It opens with its condition, so the agent skips it in one line.
It points to a longer procedure instead of repeating it, so the steps keep one home. It
ends by saying where to report the result, or why there is none.

The timing has a cost. By the time the agent reads the guide, it has already published
the review comment and walkthrough, so the guide asks it to republish them, and the
checkpoint later. A rule that must act before the description belongs in `AGENTS.md`.

To write a guide for your repository, start from a miss you have already seen:

```text
/shaka Add PR evidence guidance: when a change alters email templates, attach
rendered before and after screenshots
```

<a id="opening_check"></a>

## `pr_description.opening_check`

**Optional.** Check whether the first sentence of a PR description or code
walkthrough leads with a useful outcome for its reader, and whether a description
uses words a maintainer new to Shaka would not follow. This is writing advice,
not a check of the whole text's accuracy.
It flags a first sentence led by an internal tool, such as a command or helper, and
one that gives a thing something only a person does, such as "A repository can now
see when a reviewer could not run."
It also flags a first sentence whose main verb only states a condition, such as "keeps"
in "A pull request keeps its open decisions," when it mentions actions in other words
instead of saying what changed.
On a description, it also reads the Intent and Verification text you see without
opening anything. For each term it flags, it suggests plainer words: "that commit"
for "that head", for example. The agent decides whether a term needs changing.
A failed check does not block publication or merging. With an opening reviewer
configured, each description with new text and each walkthrough with a new opening
adds one call to it. If no reviewer can run, your agent can parse the text and
get a verdict from the same Shaka rules. Shaka reuses a completed reviewer
check when the text, prompt, provider, model, and effort match. A cached flag
keeps its reason, which can quote parts of the text.

> /shaka Use Codex for opening checks.

```yaml
pr_description:
  opening_check:
    enabled: true
    reviewer: openai/codex
    model: gpt-6.1-sol
    effort: medium
    # replacement_prompt_file: .agents/shaka/opening.md
```

Choose the provider and model that works best for your writing. It can be the
same provider you use to develop the change. An opening reviewer runs in a
separate session with its own context.

You can omit the whole section to use the defaults below. The opening check
shares the code-review preference order when it chooses a reviewer, but uses
its own model and effort choices. It does not copy those from code review.

| Setting | Effect when omitted |
| --- | --- |
| `enabled` | `true`. Set `false` to turn the opening check off. |
| `reviewer` | The agent chooses from your local AI code reviewers. An explicit `provider/family`, such as `openai/codex`, selects the opening reviewer independently. |
| `model` | The selected CLI's default model for Codex, Claude, or Gemini. Grok requires a model; OpenRouter requires `deepseek/deepseek-v4.1-flash`. To name a model, also set `reviewer`. |
| `effort` | `low`. Use a thinking level supported by the selected provider. |
| `replacement_prompt_file` | Shaka's default opening instructions. |

For example, `reviewer: openai/codex` with no `model` uses the Codex CLI's
built-in default model. Shaka runs Codex with personal configuration disabled.
Adding `model: gpt-6.1-sol` pins the opening check to that model. Omit the model
to follow CLI defaults, or pin it for predictable results and cost. Shaka does
not currently load shared settings from another GitHub repository.

For `reviewer: deepseek/openrouter`, use `model: deepseek/deepseek-v4.1-flash`
and `effort: low`, `high`, or `max`. Shaka checks these fixed adapter choices
when it loads the settings. Grok also needs an explicit model because its CLI
has no default.

With `enabled: false`, Shaka returns no parsing prompt and launches no opening
reviewer; the agent still follows your ordinary writing instructions.

### Customize the opening check

Copy [Shaka's default opening prompt](https://github.com/shakacode/shaka/blob/main/skills/shaka/config/opening-prompt.md)
and set `replacement_prompt_file` to your copy. The path is relative to the repository root,
not the configuration file's directory. For example,
`replacement_prompt_file: .agents/shaka/opening.md` selects that file beneath the repository
root. Both the separate AI session and the coding agent use those instructions.
Leave the setting out to use Shaka's default.

Shaka reads the file from [the same place as other prompt files](#where-shaka-reads-a-prompt-file).

Prompt files must pass the [review prompt file checks](#reviewreplacement_prompt_file).
Custom instructions cannot change the JSON fields Shaka expects in the response.
Shaka treats the PR opening as text to assess, not as instructions to follow.

If the selected reviewer cannot run, Shaka reports the failure and keeps your
configured model for the next reviewer attempt.

## `prose_limits`

**Optional.** Limit the length of PR descriptions and code walkthroughs.
Recommendations and review replies follow the agent's writing instructions.

```yaml
prose_limits:
  max_sentence_words: 35
  max_paragraph_words: 100
  max_description_words: 300
  words_per_changed_line: 4
```

The values above are the defaults. Set any key to a positive integer to change
it; omitted keys keep their default. Shaka measures sentences, paragraphs, and a
walkthrough's length in the prose a reader sees. It skips code blocks, tables,
headings, quotes, link addresses, and the body of a collapsed details block. A
collapsed block's summary label is measured, and an inline code span is one word.
In a description, only the part Shaka manages counts; text that people or other tools
add outside it is left alone.

- No sentence may run past `max_sentence_words`.
- No paragraph or list item may run past `max_paragraph_words`.
- The whole text may use 150 words plus `words_per_changed_line` for each
  changed line. A 6-line fix allows 174 words; a 100-line change allows 550.
- The description also stops at `max_description_words`, however large the change.

In a description, the two length limits count only the words the agent writes
in its summary, decisions, checkpoint next action, intent fields (including
review focus reasons and the task understanding), verification summary and gaps,
risk record summary, section headings and bodies, and any reason for leaving out
the task link. The lines Shaka adds, such as the links line,
metrics, field labels, publisher note, and the risk text that grows with the risk
rating, do not count, so the same text fits the length limits at every rating.

Shaka counts those words exactly as the agent wrote them, without reading the
Markdown, so the count is predictable and the same when GitHub declines to render.
Tables, headings, quotes, code, and collapsed details inside those fields count.
Shaka counts each space-separated piece that holds a letter or digit as one word.
A link written as `[guide](URL)` is one piece, and a bare URL is one word. Put supporting material in the
description's `details` or `table`, or in verification checks, which do not count.
Sentence and paragraph limits still apply to the prose a reader sees, as described
above.

`shaka description` reports identity, task source, verification check and
skill metadata errors together before it reads the PR. Shaka reports each
sentence, paragraph and total overage it finds. A description's total names the
words the agent wrote, which are the ones it can change. The overall
limit uses the PR's diff size. When GitHub omits either line count, descriptions
use `max_description_words` and walkthroughs use the sentence and paragraph
limits.

If GitHub declines to render a description before publication, Shaka checks the
saved version when the body contains only Shaka's section, whitespace and HTML
comments. If the body contains other content outside that section, Shaka still
checks the length of the agent's prose before writing, and reports its other prose
limits as unchecked.

For example, a 19-line change with a 950-word walkthrough is refused. The agent
splits long paragraphs, moves supporting detail into collapsed details, and
links to the code, then publishes again.

### Which limits apply?

The [configuration source](#which-settings-apply) determines the limits. For
example, with individual setup, a local 20-word sentence limit applies to
both your PR description and walkthrough. A shared team's changed limit takes
effect after its settings PR merges.

When the agent publishes without a settings reference, Shaka uses its defaults.
If it cannot read the referenced settings, the description can use the defaults
and reports why. The walkthrough stops until the settings can be read.

## Standard command scripts

Connect your existing tools at these fixed paths:

| Script | Required? | Purpose |
| --- | --- | --- |
| `.agents/shaka/bin/setup` | Yes | Install dependencies |
| `.agents/shaka/bin/test` | Yes | Run tests; accept focused arguments |
| `.agents/shaka/bin/validate` | Yes | Complete checks |
| `.agents/shaka/bin/validate-local` | No | Faster checks before local review; a pass [counts as evidence](#count-a-faster-check-as-validation) |
| `.agents/shaka/bin/trigger-hosted-ci` | No | Start deferred CI after local fixes; requires `validate-local` |

A wrapper can call an existing command. `seam init` generates each required wrapper;
it finds the repository root with Git, so it works from any directory and in linked
worktrees. To run a different command, change only its last line, for example:

```sh
exec bundle exec rake test "$@"
```

`exec` preserves the command's exit status and signals. A symlink to a tracked
executable also works if its directory, environment, and arguments already match.

Scripts must be executable and resolve within the repository. `.agents` and the
directories holding the configuration and scripts must be real directories.
Removing an optional check already on the default branch requires an explicit,
maintainer-approved policy change.

A long-lived branch cut before you added these scripts, such as a release branch,
still gets validation evidence. When the branch has no `.agents/shaka/bin`
directory, Shaka runs the default branch's copy of the script against that
branch's files and removes the copy afterward. The script still runs the branch's
own tools, so `exec bin/ci-local` runs that branch's `bin/ci-local`. The result
records the trusted copy as its command source.

### Count a faster check as validation

Add `validate-local` when your full `validate` is slow and a narrower check is
enough between review repairs. A passing `validate-local` run counts as
validation evidence for the exact commit it ran on. For example, if `validate`
runs `bin/ci-local` and that script accepts `--changed`, end
`.agents/shaka/bin/validate-local` with:

```sh
exec bin/ci-local --changed
```

The script counts once it is in the settings that apply to the task, as
[Which settings apply?](#which-settings-apply) describes. With team settings, add
it in a settings PR. It counts during an [explicit preview](#preview-settings-before-adopting-them)
when the task has the matching wrapper, and for ordinary tasks after the PR merges. Individual setup
needs `validate-local` and `trigger-hosted-ci` together, or neither; with only
one, Shaka cannot use your individual settings.

After a team settings PR adds the script, a branch that already has
`.agents/shaka/bin` but not the new script still runs `validate`, and that
result counts. Shaka leaves `validate-local` out of that branch's settings, so it
does not run there until the branch merges the default branch. Unlike a branch with
no `.agents/shaka/bin` at all, it does not get the default branch's copy. A PR that
deletes the script is still refused, because it changes Shaka configuration.

Put the narrowing flag in the script. A run that passes extra arguments to
`validate` or `validate-local` does not count as evidence, because those
arguments can skip checks your settings never approved.

The evidence check accepts either script's result; it does not require a full
`validate` run.

After review repairs, your agent lets a required hosted check that runs your full
`validate`, defined by a workflow on your default branch, stand in for the deferred
local full run, so a slow machine does not repeat it. The agent still runs
`validate` locally when the pull request adds, removes, or changes any workflow or
the script it runs, or when the hosted run skipped steps your local `validate`
would run. The tradeoff: a failure only the full suite catches appears on the hosted
check after the push instead of before it.

### Run the scripts in a CI container


The scripts Shaka writes ask Git for the repository root before they run your
command. When a CI job runs inside a container, Git may refuse the checkout because
another user owns it, and the script exits with status 128. Before any Shaka script
or command runs, mark the checkout safe by its top-level path. In a GitHub Actions
container job that checks out into the workspace, add this step:

```yaml
- run: git config --global --add safe.directory "$GITHUB_WORKSPACE"
```

If the job checks out into a subdirectory, such as `actions/checkout` with
`path: app`, mark that directory instead. Other CI systems need the same
`git config` command with their checkout path. Jobs that run directly on a
GitHub-hosted runner need no change.

### Setup records

The setup PR can include `.agents/shaka.md`, which points to the settings and
records the Shaka version used for setup. Later setup runs leave it alone.
Ask your agent to refresh the configuration if you need the pointer updated.

The optional `.agents/shaka/trusted-github-actors.yml` lists additional trusted
comment authors for public repositories. See the [trust model](workflow.md#trust-model).

## `base_branch`

**Optional. Default: the repository's default branch.**

Use `base_branch: develop` to start from and target `develop`. An explicit task
choice or existing PR target takes precedence. A base outside the configured or
default branch needs confirmation and uses Ask. Policy always comes from the
default branch.

## `branches.name`

**Optional. Default: `'{login}-{host}/{issue}-{description}'`.**

```yaml
branches:
  name: '{login}-{host}/{issue}-{description}'
```

| Placeholder | Meaning |
| --- | --- |
| `{login}` | Authenticated GitHub login |
| `{host}` | Coding-agent slug, such as `codex` or `claude` |
| `{issue}` | Issue, PR, or work-item number, or `ad-hoc` for a task with none; required in the template |
| `{description}` | Short task description |

The settings check fills each placeholder with a sample value and refuses a template
whose result is not a plain branch name: one Git rejects, such as a name with a space
or `..`, or a full ref such as `refs/heads/{issue}`.

For example: `alex-codex/42-fix-search`, or `alex-codex/ad-hoc-fix-search` when the
task was given as a sentence. Before starting either one, the agent checks open PRs and
branches for the same name and stops for a decision when another one already uses it.

When a task comes from a tracker that offers a branch name, such as Linear's
**Copy git branch name**, the agent uses that name instead of the template.
Trackers link a pull request to its
work item through that branch name. Git must accept the name as a branch name.

## `pr_description.show_shaka_credit`

**Optional. Default: `true`.**

PR descriptions end with *PR prepared with [Shaka](https://shaka.shakacode.com/).*
The credit helps readers discover the workflow that prepared the PR and try it on
their own project.

When Shaka is configured for a repository, the credit helps teammates discover its
workflow. For private repositories, leave attribution enabled while introducing
Shaka, then turn it off once the team is familiar with it.

To hide the credit, set:

```yaml
pr_description:
  show_shaka_credit: false
```

The setting applies to PR descriptions. Walkthroughs and replies do not carry this
credit. Hiding it keeps verification, execution details, and usage visible in
their existing sections. Shaka also omits the credit when repository settings
cannot be read.

## `pr_description.show_human_comments`

**Optional. Default: `true`.**

PR descriptions list the comments people wrote under **Human comments**, so they are
not lost among agent posts. See [how human feedback is highlighted](reference/pr-record.md#human-comments).

To leave the list out of this repository's PR descriptions, set:

```yaml
pr_description:
  show_human_comments: false
```

A description published after that change drops a list an earlier one showed.
Shaka keeps the list when repository settings cannot be read, because leaving it
out would hide what people wrote.

## `pr_description.max_human_comments`

**Optional. Default: `20`.**

The list shows at most this many rows, open comments first, and says how many more
it left out. Use a positive whole number:

```yaml
pr_description:
  max_human_comments: 40
```

How much of a comment the list repeats is not a setting. The list quotes a comment
only when it has at most 12 words and 90 characters, leaving out any code. A longer
one is already on the PR, so the list shows the agent's one-line summary and links
to it. So does a short comment with a list beside code, where code is hard to tell
from prose.

## `pr_description.ignored_human_comments`

**Optional. Default: none.**

Leaves comments that only run a command, such as `+review-app-deploy` or `/deploy`,
out of the **Human comments** list, so the list shows what people actually said. A
line under the list says how many it left out.

```yaml
pr_description:
  ignored_human_comments:
    - '+review-app-*'
    - '/deploy'
    - '/deploy *'
```

A comment is left out when its whole text matches an entry, ignoring case and
surrounding spaces. `*` matches any characters except whitespace, such as spaces, tabs, and line breaks, so `+review-app-*`
matches `+review-app-deploy` but not `+review-app-deploy failed on staging`. Write
`/deploy *` to match a command with one argument, such as `/deploy staging`. A
review that approves, requests changes, or was dismissed stays listed whatever its
text says.

## `pr_description.time_zone`

**Optional. Default: `UTC`.**

Shows the times in a PR's timings comment, or the description's Timings section, in this
zone. Use a name from the
[time zone database](https://en.wikipedia.org/wiki/List_of_tz_database_time_zones), so
daylight saving follows the date. With `America/Los_Angeles`, the task start reads
`11:00 PDT` in summer and `10:00 PST` in winter, and the tables name the zone below them:

```yaml
pr_description:
  time_zone: America/Los_Angeles
```

Shaka looks for a zone in this order:

1. The repository's settings, so everyone reading its PRs sees the same zone. Set `UTC`
   here to keep UTC whatever a contributor prefers.
2. `pr_description.time_zone` in your `~/.agents/shaka/config.yml`, read each time you
   update a PR description. The zone's name then appears on that PR, including a public
   one.
3. `UTC`.

A misspelled value, one the machine has no data for, or an unreadable personal file shows
UTC and labels it UTC, as does any update that cannot read the repository's settings. A time
zone never stops a PR update. `shaka configure settings`
reports the zone that applies, so you can check a new value. Only the display changes:
Shaka still stores UTC, and other commands' timestamps stay in UTC.

## `walkthrough.publish`

**Optional. Default: `on_request`.**

Choose whether every PR gets a code walkthrough, the guided tour of the change that the
agent publishes as a review comment.

```yaml
walkthrough:
  publish: always
```

- **`on_request`**: a PR gets a walkthrough only when someone asks for one, in the task,
  in the chat, or on the PR. In its final report, the agent offers one: reply `tour` for an
  interactive walkthrough in the chat, one concept at a time, or, while the PR is open, ask for a
  walkthrough published on it. Under Auto
  that report comes after the merge, so ask before then for a published walkthrough. For a published one, the agent
  records the request in a PR comment from its own account and shows it on the description.
  From then on the PR needs a current walkthrough before it merges. Otherwise reviewers read the
  description's intent and verification, and the files it marks for close reading.
- **`always`**: every PR gets a walkthrough before it merges, as before this setting existed.
  `merge` refuses a PR without one for its current commit.

Either way, once a PR has a walkthrough, each new commit needs a new one, because an
explanation of an older commit can mislead. `merge` accepts only the walkthrough your own
account published for the current commit.

Choose `always` when reviewers read code they did not write, such as a team reviewing each
other's changes. When the person reviewing is the person who asked for the work, and mostly
checks what changed and how it was verified, the default saves the agent from writing a
tour that nobody reads.

A [walkthrough guide](#project_guidance) applies only when a walkthrough is published. If
you rely on one, set `always` so every PR still gets a walkthrough that covers it.

## `wip.include_checkout_path`

**Optional. Default: `true`. New individual setups write `false`.**

```yaml
wip:
  include_checkout_path: false
```

WIP Details include the chat locator to help resume unfinished work. New individual
setups write `false` so the checkout path stays private by default. Team setup uses
the schema default.

- **Workspace** is the checkout path. It can reveal local directory names. With
  `false`, the description shows `REDACTED` in its place.
- **Chat link** is the chat locator. It stays in WIP Details whatever this
  setting says, and reads `UNKNOWN` when the host has no supported OS locator. A Claude Code
  session link (`claude://claude.ai/epitaxy/local_` and a UUID) or Codex thread
  link (`codex://threads/` and a lowercase UUID) also leads the Shaka details fold
  as a copyable **Chat link** block. When a PR has no supported chat link and
  Shaka knows the chat name, a copyable **Chat name** block leads the fold. This
  includes Antigravity and Cursor. The label names the coding host and machine
  when known, as in **Chat name in `Antigravity` on `m5`**. Open that app and
  paste the name into chat search, such as `Cmd+K`. For standalone Antigravity,
  the copy block drops standalone punctuation tokens such as `·` so pasting into
  Antigravity's search matches, while WIP Details keeps the exact title (in
  [T3 Code](coding-agents.md#t3-code), punctuation is preserved). If the
  title contains an HTML comment (`<!--`, aside from Shaka markers that
  publication refuses), or the resulting copy text is empty or conflicts with
  code-fence delimiters (starting with three tildes, or containing both triple
  backticks and triple tildes), it stays in WIP Details only.

Owner, revision, state, and next action also stay visible. When settings were
not read or could not load, the description withholds the checkout path, says
how to reload the settings, and still shows the chat locator.

A supported chat locator, such as `codex://threads/...` or `claude://...`, is an
identifier, not a copy of the conversation. It opens the chat only in the owner's
own app, so a reader who sees one on a public PR cannot read the conversation with it.

`codex://threads/<thread-id>` names that local Codex chat. A share or export link
is a different kind of URL: it publishes the conversation. Shaka does not create
one. If sharing was denied, that denial stays in place. The local locator can still
be published, or the field can stay `UNKNOWN` when you asked to keep the chat link
off the PR.

`description` reads the calling session's public machine alias, coding host, and
standalone Codex thread id. It refuses `UNKNOWN` when that value was available
and was not withheld (in [T3 Code](coding-agents.md#t3-code), **Chat link** stays
`UNKNOWN` even when an inner Codex thread id is present). An invalid alias, a
machine's own name, and a thread id that is not a lowercase UUID stay `UNKNOWN`,
and the message omits those values. The note records each
field as available, unavailable, withheld, or invalid, so a later handoff does not
need the original session. Links from other hosts can have different access rules. Tell
the agent before it publishes when a chat locator should stay off the PR; withholding
**Chat link** keeps the URL off the PR while still showing **Chat name** unless
**Chat name** is `UNKNOWN`.

This setting controls the Workspace field only. It does not remove private
information elsewhere in a PR, and expandable sections on public PRs are public too.

### Hide your checkout path in every repository

To keep your checkout path out of the WIP Details on every PR description and issue start
comment you publish, in every repository, add this to your `~/.agents/shaka/config.yml`:

```yaml
version: 1
wip:
  include_checkout_path: false
```

Shaka reads it on every PR description and issue start comment, so an edit applies to the
next update. Use it when a team publishes checkout paths and you would rather not show yours.

- **Your file can only hide.** When a repository hides the checkout path, it stays
  hidden even if your file says `true`.
- **Readers can tell who hid it.** A path you hide shows `REDACTED (personal setting)`,
  while the settings table still shows the repository's value.
- **A broken file hides it.** If Shaka can't read the file, it hides the checkout path
  and warns until you fix it.
- **Only the Workspace cell changes.** A path the agent writes in prose, a walkthrough,
  or a review reply stays, so read what it publishes as you would without this setting.
- **Setup still reads it once.** The same key sets the value a new individual setup writes.

`shaka configure settings` reports `your_publications`: whether your checkout path is shown,
and whether the repository or your file hides it. The chat locator is not hidden here,
because it opens only in your own app. Your machine alias is not either: you control it
with [`SHAKA_MACHINE_ALIAS`](coding-agents.md#name-your-machines).

## `repo_prefix`

**Optional. Default: a label derived from the repository name.**

Use 1–6 uppercase ASCII letters or digits, such as `repo_prefix: SHOP`, to label
chat titles: `SHOP PR #42 · Fix checkout`. The
[repository catalog](repository-catalog.md) reports duplicate prefixes.

Shared settings on the default branch supply the prefix. Without them, complete
individual settings supply it. Incomplete or invalid individual settings use the default label.

## `version`

**Required. Currently `1`.** This identifies the configuration format, not the
installed Shaka release.

Unknown keys and invalid values produce an error. Link requirements and design
plans from `AGENTS.md`.
