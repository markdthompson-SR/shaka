# Understanding PR timings

Follow the **Timings** link in the row of links at the top of the description to
see how long the PR spent between checkpoints and how long it waited for a person to
respond. The timings live in their own PR comment, so the description
keeps its room for the change itself. Shaka posts that comment after the PR's first
description update, which still shows every timing, and links it from the next update.
After that, each update edits the comment before it publishes the description, so the
link stays the same and an update notifies no one. Each GitHub account that publishes
keeps its own comment, and the description links the comment of the account that
published it last. If two updates post a comment at the same moment, that account's later
updates link the older one and the newer one stays unused.

Once the description links the comment, it keeps one line under the estimated cost that
splits the time by what the PR waited on:

> **Time:** 8h 7m. Local checks 62%. Waiting on a person ~27%. Agent ~11%. [Timings](#)

- **Local checks** are the validation, local review, and checkpoint runs, counting
  runs that overlap once. A check that runs during a labelled wait counts here, so
  that wait adds only its minutes without a check to the next part.
- **Waiting on a person** adds the waits an attention label marked to the time the
  agent's sessions report waiting for your answers in chat. The line adds those chat totals
  without placing them in time, so it marks the share with `~`, except a share shown as `<1%`.
- **Agent** is the rest: the agent working between runs, plus anything no record covers.

When Shaka cannot read or update the comment, the comment changes during the update, or another
update already saved later timings there, the description keeps every timing under **Timings** below **Usage and cost**, as it did before the comment
existed, except the start and end of each wait on you. A session's next update reads its chat again and
puts those times back in the comment. If Shaka could not read the comment, that update shows only the timings the description and
the updating machine hold, and the next update that reads the comment brings the rest back. When the description write is refused after Shaka has updated the comment, the
comment shows the newer timings until the next update. A comment whose marker was removed
earlier is no longer a timings comment, so the update posts a new one for the next update to link.
The steps and agent time that the old comment saved do not carry over to the new one.

The comment opens with **Where the time went**: a bar of 20 colored squares, one color per
part of that split, and a table with each part's time, share, and what it is made of, such as
how many validation runs the local checks took.

Next, **Rounds** gives one row per round of checks: when it started, the wall-clock time
since the previous round ended, and how long its validation, review, and checkpoint runs
took, with ✗ on a failed run. That gap is usually the agent fixing what the previous round
found, but it also holds any wait on a person; the first round has no previous one, so it
shows a dash. A round's validation runs come first, the next validation after a review
starts a new round, and a checkpoint closes the round it runs in.

Below those, the comment folds the chart and tables that follow on this page, starting with the stretches:

| Stretch | From | To | Time |
| --- | --- | --- | ---: |
| Before the pull request | 2026-10-18 07:54 | 2026-10-18 08:26 (opened) | 32m |
| Between checkpoints | 2026-10-18 08:26 | 2026-10-18 09:54 | 1h 28m |
| Waiting on a person: answer | 2026-10-18 09:54 | 2026-10-18 19:36 (resumed) | 9h 41m |
| Between checkpoints | 2026-10-18 19:36 | 2026-10-18 21:54 | 2h 18m |
| Waiting on a person: merge approval | 2026-10-18 21:54 | 2026-10-18 23:15 (merged) | 1h 21m |

The section opens with totals for both kinds of time, for example
`Totals: 4h 18m between checkpoints · 11h 2m waiting on a person in 2 waits`.
The first total includes the time before the PR opened.

## Read the bars

Above the stretches, a chart puts the PR and its measured steps on one time axis:

```text
10-26 01:16 to 10-27 01:57 PDT (1d 0h)
                          01:16        02:47        22:54        00:25
PR                23h 6m               =.===.//19h//......====....============
Validation         2h 5m  ####       ### ### //            x xxx     xx #####
Review anthropic     13m     x # #   #   ##  //            # #       #
Review openai        28m     x # xx  #   x#  //                      #
Checkpoint        2m 54s                #   #//                    ##       ##

- before the PR  = PR open  . waiting on a person  # step  x failed  // idle wait cut
```

- **Where the time went:** the number beside each lane adds up its runs. The PR lane's
  number is the time from its first stretch to its last.
- **When something ran:** read the clock times above the bars. The first line gives the
  dates and the time zone.
- **What ran at the same time:** marks in the same column overlapped. Each reviewer
  provider gets its own lane.
- **When the PR opened and waited on you:** on the PR lane, `-` turns to `=` when the PR
  opens, and `.` marks a wait.
- **What failed:** `x` marks a validation that failed or a review or checkpoint that
  did not finish. Those steps keep a row in the table below, with their exit codes.

A wait that fills more than a quarter of the timeline with nothing running is cut from
the axis, so one long night does not flatten everything else. `//19h//` on the PR lane
says how much idle time was removed, and `//` crosses the other lanes at the same
place. Clock times jump across a cut. A wait with a step running during it is cut only
around that step, so the label can be shorter than the wait.

Each column covers the same length of time, so a run shorter than a column still takes
a full one. A blank cell separates back-to-back runs, which can make a run look a column
shorter. When two runs share a column in one lane, the later one shows. The table below
still lists a failure that a retry drew over.

## Time to ready and merge

The model line at the top of the description ends with the AI spend. Under
Shaka metrics, the estimated cost adds how long the work took from the recorded
task start once that is known: `ready in 1h 19m` while the PR is open, then
`merged in 3h 24m`.

Before a ready time is recorded, the summary shows `ready pending`. Pending means no
ready time was recorded; it does not establish whether the PR is ready to merge.
Skipped CI reviews can leave that measurement pending until merge.

Without a task start, the cost line shows no time at all, and **Missing values**
under Shaka metrics → 🤙 Shaka details (Details on older PRs) says so. A description published before Shaka
added that note keeps `ready in UNKNOWN` until the agent publishes it again. The
agent can select the original Codex request, supply its timestamp directly, or
use a usage report that covers the whole task.

The Timings section breaks that down for the current head. Prompt to CI runs
from the task start to the head's earliest check. CI to ready runs from that
check until the head's required checks and configured CI reviews are green.
Ready to merged runs from then until the merge. After a new push, the intervals
measure the new head. `pending` is not known yet. `not recorded` means no task
start was recorded. `UNKNOWN` was not established, such as a ready time no update
recorded before the merge. None of them means zero.

## What each stretch means

| Stretch | Starts | Ends |
| --- | --- | --- |
| Before the pull request | Recorded task start, or the PR's first commit when unavailable | The PR opens |
| Between checkpoints | The PR opens, or a wait ends | The next wait starts, the PR merges or closes, or this update |
| Waiting on a person | The agent asks for your answer, your merge approval, or a manual resume | The agent resumes, or the PR merges or closes |

Shaka can read the selected original turn’s timestamp from a local Codex
session. It also accepts an explicit timestamp or uses a whole-task
implementation usage report. When the PR branch is in the same repository,
Shaka can also reuse the start saved in its timings comment or description. This includes planning and
implementation before the first commit. The
**Before first recorded validation** interval shows the elapsed wall-clock time
from that start to the earliest recorded validation run, including a focused test.
It overlaps the stretches and is not added to the totals again. Missing start or
validation records are reported as unavailable.
If a validation timestamp predates the reported start, the interval is unavailable
and description publication continues.

Shaka reads PR opening, closing, commit and label times from GitHub every time it updates the description. A
wait is the time one of the attention labels stayed on the PR:
`awaiting-answer`, `awaiting-merge-approval`, or `awaiting-resume`. The agent
adds a label when it stops for you and removes it when work resumes.
Time under `awaiting-qa` remains in the time between checkpoints.

## Read the limits

- Times are wall-clock time in the [configured time zone](../settings.md#pr_descriptiontime_zone),
  UTC by default, and include nights and weekends.
- A wait ends when the agent resumes, which can be slightly after you replied.
- Time between checkpoints includes the agent's work, checks running, and any
  wait the agent did not mark with a label.
- Without a recorded task start, the timeline starts at the first commit and
  excludes earlier work. A rebase can move that date; when it falls after the PR
  opened, the first row is omitted.
- The agent selects which request began the task. A start inferred from usage
  measures from the first response in the report and may omit earlier planning.
- The `shaka description` result reports whether the stored timing matched, was
  still pending, was unavailable from current evidence, or could not be verified
  against the published record.
- The ready time appears once a description update or a watch sees the gate green,
  so it can be missing until the description next updates. It stays missing when
  the configured CI review did not run, such as a review skipped for a small change.
  In Shaka's own repository, a workflow runs after each merge into the default
  branch, including one you click on GitHub. When the description already has
  Shaka's timings, it records the merge time. It also records the ready time if
  the required checks and configured CI review passed before the merge. Rerunning
  one of those checks after the merge leaves the ready time UNKNOWN unless a watch
  or an earlier description update recorded it first. Other repositories do not run this workflow.
  When GitHub has no ready timestamp, a fork PR can keep the displayed ready
  time for the same head and mark it unverified. The description command reports
  that gap too.
- Every labeled wait counts, however short. A wait of a few seconds can be a
  quick reply or the agent relabeling the PR; the label history cannot tell them apart.
- When a PR has waited many times, the table shows the latest 30 stretches. The
  totals still include every stretch.
- The description shows timings as of its last update. The agent asks for your
  merge approval after that update, so when you merge on GitHub yourself, the
  final wait appears only if the agent updates the description again.

If GitHub cannot supply the timeline, the section says so and the rest of the
description still publishes. The next update tries again.

## Measured steps

Below the stretches, the section adds up each kind of step, for example
`Measured steps: Validation 13m (1 run) · Local review 6m 20s (8 runs on 4 commits)`.
Local review and product checkpoint totals also count the distinct commits those
runs judged, including runs that did not finish. Eight runs on four commits could be
two reviewers on each commit, or five runs on one and one on each of the others. The
count is left out when an earlier update recorded one of those runs without its commit. With the bars,
a second line names the models and machines that ran them. The machine reads
`UNKNOWN` when `SHAKA_MACHINE_ALIAS` is not set; setting it is described in
[Name your machines](../coding-agents.md#name-your-machines).

When a validation script reports its phases, a line adds them up across runs, for
example `Validation phases: tests 8m 20s · rubocop 1m 40s (2 of 3 validation runs
reported phases)`. In Shaka's own validation, a `select-*` phase shows how the
runner selected tests. `select-scoped` means it found relevant tests and `select-empty`
means none applied. For a full-suite fallback, the phase name gives the reason,
such as `select-full-unmapped` when the runner cannot map a change to tests.
`select-full-requested` means validation ran the full suite directly.
The `tests` time includes selection. These phase records come from Shaka-managed
validation.

[Configure your repository](../configure-repository.md#show-where-validation-time-goes)
explains how a script reports phases. When the machine slept while steps ran, such as
a laptop closed during validation, `Machine asleep during steps` says how much of the
step time that was.

Steps that passed or finished appear only in the bars. A step that did not gets a
row with its exit code. A validation run reads `failed`. A review or checkpoint reads
`not completed`, because its result says only whether it finished; its findings and
recommendation are in its own PR comment.
For example:

| Step | Started | Time | Result | Model | Machine |
| --- | --- | ---: | --- | --- | --- |
| Validation: validate | 2026-10-18 08:05 | 13m | failed (exit 1) | — | m5 |
| Local review | 2026-10-18 08:20 | 58s | not completed (exit 1) | openai · gpt-6.1-sol · medium | m5 |

If the bars cannot be drawn, the section lists every step in this table instead, and
the rest of the description still publishes.

The steps come from Shaka's timing log on the machine that ran them. A step
belongs to the PR when it reviewed one of the PR's commits, or, for a validation
run, when it tested exactly the files a commit holds. Each description update keeps
the steps earlier updates saved, so steps from another session or machine stay listed.
Shaka saves them in the timings comment, and in the description while it shows every
timing, and reads both. Each account reads only its own comment, so a second account that
starts updating a PR keeps only the steps its own machine logged and any the description
still carries.

Limits:

- A step overlaps the stretches above. A validation run during a wait, for
  example, appears in both.
- A validation run of files never committed, such as a failing run before a
  fix, is not listed.
- A rebase replaces the PR's commits. Steps logged against the old commits stay
  listed only if an update published them before the rebase.
- Only the PR's latest 100 commits are matched.
- On a PR from a fork, whose author can edit its description, earlier updates'
  steps are not kept. Only steps logged on the machine making the update appear.
- Shaka keeps the latest 50 steps, and the bars and totals cover only
  those. The table shows the latest 30 of its rows. The section notes either cut.
- A step logged on a machine that never updated the description afterward is
  missing, so treat the totals as what was recorded, not the whole task.
- The earliest recorded validation time survives the step retention limit once
  published. If older steps were already dropped before that time was saved,
  the interval stays unavailable.

## Agent time

The last line shows where the agent's own time went in each chat session that
updated the description, for example:

`Agent time: 2h 10m working in 2 sessions: model 1h 20m · validation 25m · Shaka helper 15m · files 5m. Waiting on a person: 12m on questions, 5h between turns.`

- **Working** is time inside the agent's turns, from your message, or a wake such as
  a finished background job, to the agent's last action in that turn.
- **Model** is working time when no tool was running: reading, thinking, and writing.
- Each tool category is how long those tool calls took. Calls in one category that
  ran in parallel count once; calls in different categories that overlapped count in
  each, so the categories can add up to more than working time. Shell commands are sorted by what they ran: validation for tests and
  lint, including package scripts named `test` or `lint` such as `npm run lint` or
  `yarn test:unit`, review for local reviews, Shaka helper for other `shaka` commands, and
  git/GitHub for `git` and `gh`. A command run inside `$(...)` or a script file counts as other
  shell.
- **On questions** is time the agent's questions to you stayed open. **Between turns**
  is time between the agent finishing and your next message.

Shaka reads the chat transcript of the session updating the description, from the
recorded task start, or the PR's first commit when no start was recorded. It works
for Claude Code, Codex, and Antigravity. If environment markers for more than one
host are set, Shaka skips reading a fresh transcript and keeps eligible
same-repository carried sessions. Only the totals reach the
PR, plus, in the timings comment, for each session, when its latest 20 waits on questions and 20 waits for your
reply started and ended, to the second. Questions open at the same time count as one wait. A question
with no recorded answer time, such as one still open or marked as failed, or a wait that starts
and ends in the same second, counts only in the totals. When the comment would pass GitHub's length
limit, that update drops every session's wait times; a session gets its own back only when it next
updates the PR. Commands, prompts, and output stay on your machine. A command started in
the background counts only the moment it took to start, so its time appears under
measured steps instead. A command still running when the description updates counts
up to the agent's last action, and one that started before the task start counts from the start. Each session keeps its latest totals, so a session that never
updated the description is missing.

To compare these numbers across many PRs, see
[find what slows delivery across many PRs](../working-with-shaka.md#find-what-slows-delivery-across-many-prs).

[Usage and cost](usage-and-cost.md) explains the section beside it.

## Local timing log

For a retrospective, ask your agent to read Shaka's local timing log at
`~/.local/state/shaka/calls.jsonl`. It records helper commands, durations,
outcomes, repository and commit identifiers, and issue or PR numbers. When
available, it also records the reviewer model, the Git tree hash for
validation, the validation phases, the time the machine was awake, and the chat
session that ran the command. It does not record paths or task text. The log
stays on your machine. Set `SHAKA_CALL_LOG=off` to stop recording, or set it to
a file path to move the log.
