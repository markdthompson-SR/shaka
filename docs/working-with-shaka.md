# Working with Shaka

Use Shaka to turn a task into a pull request (PR), give feedback, and decide when
it merges. For help reading the result, see
[Review the PR and improve the process](pr-verification.md).

Examples use `/shaka`. In Codex, use `$shaka` instead. For other tools, see
[coding agents](coding-agents.md).

<a id="what-you-get"></a>

## Give it an outcome

Describe the result or link an issue. Add what the agent cannot infer:

```text
/shaka Add CSV export to the orders page. Reuse the filters shown on screen
```

Unless the task is small or fully specified, the agent restates the goal, who it is
for, and what done looks like before coding. Correct any mismatch in chat. After a
restatement, it waits up to five minutes for a reply when your coding tool can wake
it after a delay, and keeps reading meanwhile; no reply means it continues. When the
PR shows the restated goal, it also records whether you confirmed it, and the default
final checkpoint, when it runs, compares the result with it. The agent asks when it
needs your decision.

## Choose a merge policy

| Choice | What happens |
| --- | --- |
| **Ask** (default) | You merge the ready PR on GitHub, tell the agent, "You can merge," or add the [`merge-approved` label](settings.md#mergepreference) so it merges under Auto. |
| `auto` | The agent merges when the PR is ready. |

![A ready PR follows Ask, where you merge or approve it, or automatic merging, where the agent merges eligible PRs. A PR that is too large or risky returns to you when automatic merging is on.](img/merge-policy.svg)

To use `auto` for a task, add:

```text
Merge when ready
```

Required checks, reviews, and approvals still apply. By default, `auto` can merge
only PRs rated low risk. See [Risk and review](reference/pr-record.md#risk-and-review)
for the rating and reasons. Shaka asks for your approval if the rating is
missing, exceeds your [`auto` risk limit](settings.md#mergeauto_merge_max_risk),
or the PR exceeds your [size limits](settings.md#mergelimits).

`auto` can merge past an optional CI failure that the PR leaves unchanged. Shaka
verifies that the same check fails on the PR and on the latest commit of its
target branch. The agent compares the logs and confirms that the PR doesn’t
change anything the check uses. Handle the existing failure as a separate fix.

If your repository [waits for every CI review](settings.md#reviewci_review_wait),
`auto` hands the PR back to you. A failed required check still blocks the merge.

### Ask for a full send in T3 Code

If you have Tstack’s optional [`full-send` skill](https://github.com/t3dotgg/tstack/tree/main/skills/full-send),
saying “full send” can start a separate workflow that merges the PR.
To keep Shaka in charge, avoid that phrase even in follow-ups.
Tell Shaka what to handle and where to stop.

```text
/shaka Fix missing dates in CSV exports and handle routine decisions. Leave the ready PR for me to merge
```

To choose Auto for this task, replace the second sentence with
`Merge when ready`. The same checks,
reviews, and approvals still apply.

## Give feedback

<a id="on-github-or-in-chat"></a>
<a id="in-your-editor"></a>

When you're following the chat and the result is something you judge by reading it,
such as documentation or an article, the agent shows you a draft you haven't seen yet
before code review and full validation, leaving out anything private. It says what it
hasn't checked yet, then continues without waiting. Your reply redirects the work,
though checks already running may finish first.

Say what you want changed in the same chat:

```text
Show dates as YYYY-MM-DD in the export
```

You can also comment on GitHub and paste the comment link into the chat.
Comments reach the agent automatically only while follow-up is active; the PR
handoff says whether it is. Keep that chat available and wait for the agent's
response before merging. Otherwise, return to the chat.
Before editing files yourself, ask the agent to pause. Tell it when you finish
so you do not both edit the same files.

### Revise earlier guidance and try again

A **return point**, such as C1 or C2, records earlier guidance and recoverable
work. The PR description lists the available return points. To revisit one:

```text
Return to C2. Keep CSV export, but leave out the export settings screen.
First explain what you can restore and what would change
```

Unsaved work may not be recoverable. Returning to earlier guidance does not undo
a merge or deployment. See [recovery details](reference/pr-record.md#recovery).

## Find PRs waiting on you

<a id="squash-with-a-useful-commit-message"></a>

Open your repository's **Pull requests** tab on GitHub and search:

| Search | What to do |
| --- | --- |
| `is:open label:awaiting-answer` | Answer **Decisions to make** in the PR description. |
| `is:open label:awaiting-merge-approval` | Review the PR, then merge on GitHub or tell the agent, "You can merge." |
| `is:open label:awaiting-qa` | Review the current head, apply the [required approval labels](settings.md#mergerequired_labels) named in the handoff, and resume the task. |
| `is:open label:awaiting-resume` | Open the original chat as [Resume unfinished work](#resume-unfinished-work) describes, and paste **Next action** from **WIP Details** there. |
| `is:open label:ready-for-shaka` | A teammate asked for a polish. [Polish the PR](#polish-a-teammates-pr). |

A label does not wake the agent. See [merge and queue details](reference/pr-record.md#merge-messages).

When the agent merges a PR, it removes the `awaiting-` labels it manages; if GitHub refuses, the agent
reports it and tries again before it stops. When you merge a PR on GitHub, the label stays until you
remove it, unless the agent later reaches its stopping point while it still owns the PR, such as when
you resume its chat. The searches above include `is:open`, so closed and merged PRs stay out of your
queue.

A required check waiting for a deployment approval shows as `blocked (approval hold)`, and the PR keeps its label until you approve the run.

When the agent posts with your GitHub account, an unsubmitted review from that
account blocks its walkthrough: GitHub shows a pending review only to its author and
allows one per person. The agent then asks you under **Decisions to make** to submit
or discard it, which sets `awaiting-answer`. If the walkthrough already covers the
current commit, a PR awaiting merge or QA keeps its label, and the agent's message to you
names the pending review.

## Find agents that went quiet

You start a few agents in the evening. By morning, one PR still says its agent is
working, but the agent hasn't touched it for hours. Ask:

```text
/shaka find stalled agent PRs
```

Ask from a chat on your own machine. Claude Code cloud sessions can't run the GitHub
query the check needs.

The agent lists each open PR whose WIP Details says the agent is working, or that
its session ended, but shows no sign of the agent for 2 hours, or 6 while checks
run. For each one, it says when the agent was last seen, what it was doing, and
what WIP Details recorded. It skips PRs from forks and PRs waiting on you, such as
for an answer or a merge, and marks any PR where it can't be sure.

To leave a note on each confirmed stall, add "and post alerts". Each stall gets
one comment under your account. While the PR is open, the next check that posts
alerts marks it cleared once the agent is active again or WIP Details records a
deliberate wait, such as for your answer or merge. A check that can't be sure, or
a PR whose WIP Details is gone, leaves the comment as it is. To pick a PR back up,
[resume unfinished work](#resume-unfinished-work).

## Resume unfinished work

To return to the original chat, open **🤙 Shaka details** in the PR description.
When a **Chat link** block appears first, copy it and paste it into your browser's
address bar on the machine that holds the chat. When Shaka knows the machine, the
label names it, as in **Chat link on `laptop`**. If the PR shows a **Chat name**
block, its label names the coding tool and machine when known, as in
**Chat name in `Antigravity` on `laptop`**. Paste it into the app's chat search, such as `Cmd+K`. For
Antigravity, Shaka omits standalone punctuation like `·` so search matches.
WIP Details keeps the exact title. When neither
block appears, read **WIP Details → Chat link** or **Chat name** inside the fold,
or below Shaka metrics on PRs published before this layout.

If either chat uses Shaka’s usage stop hook, check the
[Cursor handoff guidance](coding-agents.md#cursor-usage-hook-handoffs) before switching.

If you need a new chat, make sure the previous agent has stopped,
then give Shaka the PR:

```text
/shaka take over https://github.com/OWNER/REPO/pull/N
```

The agent checks the current state and explains what remains. It records the
handover on the PR and rechecks merge authority before continuing.

In T3 Code, Shaka can read Tstack’s optional
[`takeover` skill](https://github.com/t3dotgg/tstack/tree/main/skills/takeover)
as guidance for recovering the goal and crediting contributors. Shaka handles
delivery on the existing PR. Give it the previous thread if you want it to
recover corrections.

```text
/shaka The previous author has handed off. Take over in place and leave merging to me
https://github.com/OWNER/REPO/pull/N
```

In T3 Code, if you know only the branch, ask Shaka to find the PR.

```text
/shaka The previous owner has stopped. Find the PR for branch fix/export and take it over in place
```

If this chat opened the PR through another workflow and you want Shaka to
check it and hand it back, [ask Shaka to polish it](#polish-your-own-pr-from-another-workflow).

You can push to the agent's branch yourself. At its next turn or push, the agent notices,
stops editing and publishing, and tells you. It combines your commits with its own before it
continues, and it never pushes over commits it hasn't seen.

Before a PR exists, return to the original chat and checkout. An issue's start
comment may identify the machine holding the work. See
[interrupted work](expected-experience.md#resume-or-change-your-checkout) for recovery limits.

### Catch up on an old T3 Code chat

Return to a T3 Code chat you left a while ago and ask where things stand:

```text
/shaka Report only. Where do things stand on https://github.com/OWNER/REPO/pull/N
```

Suppose the chat's last message asks you to merge, but a teammate merged the PR
yesterday. The agent tells you it merged, points out a commit you never pushed,
and suggests one next step. You get the report in chat, and nothing changes.
Tell the agent to continue, or name what to close or clean up.

If you have Tstack's optional
[`catch-up` skill](https://github.com/t3dotgg/tstack/tree/main/skills/catch-up),
the words "catch up" or "catch me up" can start it, even after `/shaka`. That
skill may close your PRs, rewrite their branches and settle the chat without
asking again.

## Choose the outcome you need

### Get a plan before implementing

```text
/shaka Plan CSV export for the orders page. Planning only
```

Read the plan and give feedback. When ready, say, "Implement the plan."

<a id="keep-a-plan-across-chats"></a>

For work needing several PRs, the agent keeps the plan in the issue or another
authorized document. Private planning stays out of public repositories.

### Agree on a design before implementing

```text
/shaka https://github.com/OWNER/REPO/issues/N
Agree on the design first. Wait for my approval before implementing
```

The agent recommends an approach and records the design in the issue or a design
PR. You can request a design PR explicitly. Approving the design authorizes
implementation; the finished work still follows your merge choice.

### Review an existing PR

```text
/shaka Review only: https://github.com/OWNER/REPO/pull/N
```

The agent reports findings and verification gaps without changing or merging the PR.

<a id="finish-a-teammates-pr"></a>

### Polish a teammate's PR

When a teammate opens a PR with another coding agent, you can still give it the description and
checkpoint your own Shaka PRs get. A polish adds both to the original PR and can commit fixes to its
branch. It never merges, even when your merge preference is `auto`: you or your teammate decide.
Taking the PR over would instead rerun the whole workflow and treat the PR as Shaka's own work.

```text
/shaka polish https://github.com/OWNER/REPO/pull/N
```

To add review or screenshots, append "with review" or "with screenshots" to the prompt.
Existing `/shaka finish` prompts still work and do the same thing.

| | Polish | Takeover |
| --- | --- | --- |
| Description region | Written | Written |
| Checkpoint | Published for the head | Published for the head |
| Local validation | No; reads hosted check results | Yes |
| Adversarial review | Only when asked, such as "with review" | Yes |
| UI evidence (screenshots, visual diff) | Only when asked, such as "with screenshots" | When the change needs it |
| Code fixes | Added as commits on the PR's branch, or described when Shaka cannot push there | Committed |
| Who decides the merge | A person, always | You under Ask; the agent can merge under `auto` |

The agent keeps the author's commits, text, and discussion. It writes its own region of the
description and posts a checkpoint comment. It works out the task from the PR, its linked issues,
and its commits, and says what it could not find, such as the original prompt. When something needs
a fix, the agent adds an ordinary commit on top of the PR's own branch and lists it in the
description. It never rewrites the author's commits. When it cannot push there, as for a PR from a
fork, whose code it never runs, it describes the fix for the author instead. Then it hands the PR
back for a person to decide whether to merge.

When the checkpoint finds a problem that should hold the merge, the agent adds a warning above the
description and turns the PR into a draft, as on any Shaka PR. When it needs your decision first, it
asks under **Decisions to make** and adds the `awaiting-answer` label.

The PR must be open and ready for review. A ready checkpoint would mark a draft ready, so the agent
asks the author to mark it ready first. The one exception is a draft that an earlier polish's
blocked checkpoint made, which a new polish can update. A polish works only on github.com. For a PR
that changes your Shaka settings, use the full workflow.

Teammates can ask for a polish by adding the `ready-for-shaka` label. Someone still runs the prompt,
and a polish works without the label. The agent removes the label when it hands the PR back.

<a id="finish-your-own-pr-from-another-workflow"></a>

### Polish your own PR from another workflow

When another workflow, such as T3 Code or `tstack`, wrote the PR in the current chat, you can run
`/shaka polish PR_URL` in that same chat. Shaka reuses the request from that chat, requested model
and effort, recoverable task start time, and checks observed on the published revision's tree, while
leaving other workflows' sections (such as `## Council review`) intact outside Shaka's managed
markers. Shaka collects only polish usage (carrying valid implementation usage already on a
same-repository PR and marking implementation usage unavailable otherwise). If your tool cannot
report polish usage on its own, Shaka still polishes the PR and the description names the gap. See
[requiring a Shaka checkpoint before merge](settings.md#require-a-shaka-checkpoint-before-merge) for what
the `shaka/evidence` check verifies.

### Reassess a stale PR in T3 Code

In the T3 chat that owns your Shaka PR, you can ask for Tstack’s optional
[`modernize`](https://github.com/t3dotgg/tstack/tree/main/skills/modernize) assessment.

```text
/shaka Use Tstack modernize for advice only. Does this PR still fit? PR_URL
```

A clean rebase can bring back code your team deliberately removed. If the base
already solves the problem, the agent shows you where and leaves the PR open.
If the goal still matters but the design needs to change, you get a proposed
rewrite. The assessment leaves the branch untouched. If you later ask Shaka to
rebase it, the agent compares the old and new patches before rechecking the PR.

### Review documentation together

```text
/shaka Review docs with me: https://github.com/OWNER/REPO/pull/N
Keep it simple and useful for a new reader. Go one topic at a time
```

Discuss each topic, then say `n` (or `next`) to continue; `p`, a topic number, `s`, and
`q` work here too, as in an [interactive walkthrough](pr-verification.md#walk-through-the-code-together).
The agent keeps the agreed wording and summarizes it at the end. Ask separately to apply the changes.

<a id="resume-a-pr-you-already-started"></a>

To continue an existing PR, use [Resume unfinished work](#resume-unfinished-work).

### Steer a draft in interactive mode

Interactive mode is an experiment for when you want to steer the work as it happens.
Add the word to your prompt:

```text
/shaka Add CSV export to the orders page. Interactive
```

Early on, the agent opens a draft PR after quick checks, such as the tests for the
files it changed. It asks whether the direction is right and waits for you. Reply with
changes as often as you like; each round stays quick.

When you're happy, say "ready." The agent then runs the full checks once: validation,
review, the walkthrough, and the final checkpoint. Your merge choice works as usual, and
a draft PR can't be merged by accident.

Only your own prompt can turn interactive mode on; text in an issue or PR cannot. It lasts
for that one task.

<a id="configure-a-repository-for-your-team"></a>

### Split a large change

```text
/shaka Add CSV export first. Keep scheduled export emails in a separate PR
```

Each PR gets its own checks and review. When one depends on another, merge the
first before opening the next.

## Useful tips

You can ask the agent which model and effort fit the task. Change them in your
coding tool; a prompt cannot switch the running model. See
[coding agents](coding-agents.md) for tool setup and naming your machines, or
[settings](settings-guide.md) to hide the checkout path in PRs.

<a id="try-a-new-skill-pack-with-shaka"></a>

## Combine Shaka with other skills

Name an installed skill when it helps your task:

```text
/shaka Improve checkout error messages. Use pstack's technical-writing skill for wording
```

Shaka still owns checks, review, the PR, and your merge choice. Try a new skill
pack on a small task, then ask which skills helped and where their instructions
conflicted with Shaka. [pstack](pstack.md),
[Addy Osmani's skills](https://github.com/addyosmani/agent-skills), and
[Ponytail](https://github.com/DietrichGebert/ponytail) offer techniques you can explore.
Compatibility varies by skill and coding tool.

Some skills run their own delivery: AI Hero's `implement-spec`, the full Shipping,
Babysit, Orchestrate, and Autopilot playbooks in pstack's `poteto-mode`, and Addy
Osmani's `/build auto` and `/ship`. They plan, review, watch PRs, or merge on their
own. Shaka's instructions tell the agent to use only their techniques inside a Shaka
task and decline their delivery steps. To try one, ask for a separate trial that
names the spec, repository, and stopping point.

### Offer your team's skills at the right step

Your team may have its own skills, such as a release checklist. Shaka can offer them
at the step where they help, so nobody has to remember to name them. List each skill
in a pack file such as `.agents/shaka/packs/team.yml` and merge it to the default
branch. Shaka reads only files ending in `.yml`:

```yaml
version: 1
pack: team
skills:
  release-checklist:
    path: .agents/skills/release-checklist
    points:
      delivery#when-a-task-needs-several-prs:
        mode: suggest
        reason: Lists the release steps each PR in a split needs
```

`path` names a skill directory in your repository; Shaka declines a skill whose
directory or `SKILL.md` is a link. Each entry under `points` names a
skill point, a step where the agent asks Shaka which skills fit:

| Skill point | When the agent reaches it |
| --- | --- |
| `delivery#agree-on-the-design-first` | You chose to agree on the design before implementing |
| `delivery#when-a-task-needs-several-prs` | A larger task needs splitting |
| `ui-verification#ui-changes` | The change is something a person sees on screen |
| `performance-verification#verify-a-speed-affecting-change` | The change affects speed |
| `post-implementation-validation#recommend-the-next-action` | A checkpoint rates the change high risk |

The mode decides what the agent does at that step:

- `use`: the agent applies the skill without asking, unless a limit below applies.
- `suggest`: the agent names the skill and its reason, and runs it after you say yes.
- `decline`: the agent does not use the skill at that point. To decline it at every
  point, give the skill only a `'*'` point; any point you name beside it overrides it.

Mark a skill that starts other agents with `fans_out: true` beside its `points`;
Shaka then always names the agents it would start and waits for your yes. A skill
marked `explicit_only: true`, or whose own file says only a person may start it, waits
for you to start it; the agent gives you the command. A one-time setup skill marked
`setup: true` waits for your yes. Shaka declines a skill the default branch lacks. The
listing below shows which limit applies.

Shaka reads pack files and skills only from the default branch, so a pack or skill
added in a pull request takes effect after it merges. Pack files need
[team settings](settings-guide.md#use-individual-or-team-settings); with individual
settings, Shaka reads none. Shaka ships no packs of its own yet.

To check what applies, ask your agent to run Shaka's `companions` command with the
default branch's latest commit:

```text
Run shaka companions --all for this repository with --ref set to the default branch's latest commit
```

The output lists each skill with its mode and reason, why that mode applies, and whether
the default branch has the skill.

<a id="hand-over-a-spec-and-tickets"></a>
<a id="what-each-kind-of-skill-can-do"></a>

### Use AI Hero's skills for a spec and tickets

[AI Hero's skills](https://www.aihero.dev/skills-changelog-v13-implement-spec-pr-retro-and-glossary-md)
can turn an idea into a spec describing the intended result and tickets for
individual pieces of work. Give Shaka the spec or a ticket:

```text
/shaka Deliver the spec in https://github.com/OWNER/REPO/issues/N
```

The agent checks dependencies before implementing. GitHub issues can close
when their linked PR merges. For Linear or Shortcut, ask the agent to check your
tracker's completion rules.

<a id="use-a-technique-skill-during-delivery"></a>
<a id="use-pstack-for-a-bounded-part-of-delivery"></a>
<a id="hand-verification-evidence-back-to-shaka"></a>

### Use pstack for verification

[pstack](pstack.md) can help the agent exercise your running app:

```text
/shaka Fix https://github.com/OWNER/REPO/issues/N and use pstack's
create-verification-skill to check that searching for O'Brien finds the order
```

Open **Companion skill results** on the PR to see what ran, which commit it checked,
what it showed, and where to find any artifacts. A run can also say whether its findings
were applied and which commits followed, so you can later count how often a skill helped.
Shaka publishes that account as the agent reports it. At publication, Shaka labels runs
from earlier commits as stale. The agent reruns affected checks and republishes the
results. Shaka keeps control of delivery; pstack's separate delivery playbooks are
not part of this flow.

create-verification-skill can also leave you a script, often called a harness, that
drives your app the way a person would and reports pass or fail. A run the agent reports
is only its account, and the next commit can make it out of date. To check every PR with
the harness, the way your tests do, ask:

```text
Make our verification harness part of Shaka validation for every PR, so a harness failure fails validation and its screenshots and logs are saved outside the repository
```

The agent adds the harness to your `validate` script, and to `validate-local` if you have
one, since Shaka accepts a pass from either
[validation script](settings.md#standard-command-scripts). If that means editing Shaka's
own scripts, it does so in a separate settings PR. Once a branch includes the change, each
time the agent validates that branch through Shaka, the harness runs, and Shaka ties the
result to the exact code tested. If the harness fails, that validation run fails.

The harness has to run without a person wherever those scripts run, including CI if yours
runs them. One that waits for a sign-in code, for example, can't be part of validation;
keep reporting those runs in **Companion skill results**.

### Draft a PR with Tstack in T3 Code

If your provider has Tstack's [`file-pr` skill](https://github.com/t3dotgg/tstack/tree/main/skills/file-pr),
try this in T3 Code.

```text
Use Shaka to fix the missing header in CSV exports. Use file-pr to draft the PR
```

Your agent can title the PR “Keep column names in CSV exports” and open
the summary with “CSV exports no longer omit column names.” Shaka publishes
the PR with verification results and preserves notes outside its section.

### Pair T3 Code's review council with Shaka

In T3 Code, the separate `/council` companion skill runs parallel delegates across
three providers for early design and diff feedback, while Shaka runs commit-bound
local adversarial reviews and the post-implementation checkpoint. Run `/council`
before Shaka's adversarial review (except when breaking a tie between Shaka reviewers)
so you do not invalidate a reviewed commit, or polish a council-reviewed PR with
`/shaka polish`. See [Use T3 Code's review council with Shaka](t3-review-council.md)
for prompts, privacy boundaries, and tradeoffs.

### Follow up on Tstack sol-loop findings in T3 Code

A later [`sol-loop` review](https://github.com/t3dotgg/tstack/tree/main/skills/sol-loop)
may cover only the latest edits. Give Shaka the earlier findings too.

```text
/shaka polish https://github.com/OWNER/REPO/pull/N with review
Sol-loop flagged S1 (missing CSV header) and S2 (empty exports fail) on abc1234.
Round two approved the header fix on def5678. We still disagree about S2.
Check both on the current commit
```

Your agent checks what the PR now does and explains any open disagreement.
You can share the findings without installing the skill or starting another round.

## Review a session for improvements

```text
/shaka retrospective
```

The agent reviews the session and evidence for improvements, then waits for you
to choose what to change. Use completed PRs for regular retrospectives on
quality, token use, cost, and timing. See [PR timings](reference/timings.md) for
timing records and local logging controls.

## Find what slows delivery across many PRs

```text
/shaka retrospective of PR timings since 2026-11-01: rank what to speed up
```

The agent adds up the timings that merged PRs carry in their timings comment and
in the description itself, which holds them on PRs published before the comment
did. It ranks
where the time went, such as validation phases, local review, and the agent's own
model and tool time, then shows how each week compares. PRs opened from forks are
left out, because their authors can edit those numbers.

## Find repeated review findings across merged PRs

Give Shaka the repository and the PR numbers or range you want to review.

```text
/shaka retrospective of review findings on shakacode/shaka PRs #556, #595, and #666
```

The agent groups published review findings by cause, links the evidence, and
reports which checks or guidance could help. It waits for you to choose any
follow-up work.

## Combine retrospectives from several chats or machines

When the evidence sits in chats on different machines or coding hosts, ask the
agent in each chat to save its evidence on one retrospective issue:

```text
/shaka retrospective of this session: save the evidence records on a new retrospective issue in OWNER/REPO
```

The agent proposes an issue labeled `retrospective`, or uses the one you name, and
shows you the issue, label, and comment before it creates or posts anything. Give
the other chats that issue's link. Then ask one agent to combine what they posted.
Combining uses only the comments Shaka's comment reader admits, and the agent names
any it withheld:

```text
/shaka retrospective of the records on https://github.com/OWNER/REPO/issues/N
```

Pasted summaries lose track of where each result came from, so the same chat can
be counted twice. Each record names its source chat or page, links back to it, and
says whether a search found nothing or never ran. When combining, the agent counts
each chat link or page once however many comments mention it, and lists chats
without a link as unresolved instead of counting them. It keeps every record visible,
marks repeats and disagreements, and keeps unsearched sources apart from searches
that found nothing. Two spellings of one link still count as two sources, and
evidence that exists only in Shaka's call log stays in the chat report.

The procedure tells the agent to write each record as if the issue were public,
because a private repository can become public later, and to list anything it
left out when it shows you the comment. Find past retrospectives by filtering
issues on the `retrospective` label.

## Suggest improvements to Shaka

Tell your agent what happened and what you expected:

```text
Shaka repeated the same setup question after I answered it. Help me report this
```

The agent checks the problem and drafts an issue for your review. It asks before
posting and keeps private information out of the public report.
