# Control towers

![A central coordination tower connects three smaller towers, each with its own platform and work units.](img/coordinated-towers.webp)

Use control-tower chats to choose work and follow progress across your coding tasks.
Try [a few Shaka tasks](getting-started.md) first.

A **Repository Control Tower (RCT)** gives you one chat for choosing work and
following PRs in a repository.
A **Master Control Tower (MCT)** coordinates work across RCTs. It also tracks
dependencies, such as a library fix an application upgrade needs.

![A Master Control Tower coordinates Repository Control Towers. Each repository tower follows its delivery tasks, and each task has one owner.](img/control-towers.svg)

## Set up your towers

For Codex, ask your agent:

```text
Install Shaka's control towers for Codex
```

1. If you already have a master chat, continue there. Otherwise, choose one
   chat to coordinate your projects and run `$mct` there.
2. In each repository's checkout or worktree, run `$rct` to connect its chat
   to the master.

You can keep your current chat if the repository is saved as a Codex project on
that computer. Setup needs exactly one matching project.

In Claude Code, use `/mct-claude` and `/rct-claude` instead. In Antigravity, ask
your agent to install Shaka's control towers for Antigravity, then use
`/mct-antigravity` in your master chat and `/rct-antigravity` in each repository
chat. Use the desktop apps for tower setup; see [coding agents](coding-agents.md)
for other environments.

In Claude Code, a message from a new tower may not start the master's chat; in
Antigravity, towers record their setup locally without posting into sibling chats.
In either app, send `/mct-claude` or `/mct-antigravity` in the master again after
setting up a repository tower so the master verifies it. The repository tower is
usable before that.

In T3 Code, ask your agent to install the tower skills into the skills directory
for each provider you use (see [T3 Code setup](coding-agents.md#t3-code) for
provider directories such as `$HOME/.gemini/config/skills` for T3 Antigravity).

```text
Install Shaka's T3 Code control towers with --with-t3-towers
```

Run `/mct-t3` (or `$mct-t3` in Codex) in your master thread and `/rct-t3` (or
`$rct-t3` in Codex) in a thread opened in each repository that has
[team settings](settings-guide.md#use-individual-or-team-settings)
committed on its default branch. One master can coordinate threads across providers
in the same T3 Code environment that expose `T3CODE_THREAD_ID` and T3's native thread
tools (live end-to-end T3 tower runs have not yet been exercised across providers,
and Cursor's top-level `T3CODE_THREAD_ID` behavior is unverified). Each repository
tower records its setup and sends the master a notice when the record is immediately
readable. If the notice is deferred until after the turn or fails, run `/mct-t3`
(or `$mct-t3` in Codex) again in the master to verify the registration.

In any environment, once setup is complete, ask your repository tower what needs
attention. You choose which task starts. Setup starts no backlog work or
recurring scans.

Keep each tower set in one environment. Standalone Codex, Claude Code, and
Antigravity apps each see their own sessions. Ask the owning tower to explain
its setup, ownership, or handoff before moving work between environments.

<a id="run-a-bounded-batch"></a>

## Choose what to work on

In your repository's RCT chat, ask:

```text
What should we tackle next?
```

The RCT recommends one task and explains why it matters. When it looks right:

```text
Start that task with Shaka and Ask
```

To work on several tasks at once, ask:

```text
Suggest a batch of up to three
```

Expect a short proposal showing which tasks can proceed together and which need
to wait. You can narrow it with a request such as “Focus on checkout reliability.”

When the selection looks right:

```text
Start that batch with Shaka and Ask. Coordinate the chats
```

**Ask** brings each PR back to you for a merge decision. In Codex, Claude Code,
and Antigravity, the RCT reuses existing chats and creates any missing ones for a
batch. Each task stays with one chat through testing, review, and its PR. In
Codex and Claude Code, ask the RCT to resume a stopped chat.

In Claude Code, the tower offers each task as a session you start with a click, so
you can watch, steer, and archive it. Ask for unattended work, such as “Don't wait
for me to click,” and it starts background agents instead. Those agents don't
appear in your session list and stop when the tower chat ends. Each one opens its
own PR and stops for your merge decision, even under `auto`.

In Antigravity, when the checkout's `origin` remote and GitHub CLI default match
the verified repository, the tower launches each approved delivery as its own
tracked conversation and returns a clickable `conversation://` link alongside the
PR link (otherwise it gives you the prepared `/shaka` prompt to start in a new
chat). Each launched delivery opens its own PR and stops for your merge decision,
even under `auto`.
Because Antigravity towers do not post into existing sibling chats, open a delivery
chat via its `conversation://` link when it stops or needs your answer.

In T3 Code, `/rct-t3` (or `$rct-t3` in Codex) reconciles open PRs and active threads
across every provider, then gives you a ready-to-paste Shaka prompt (`$shaka` in
Codex, `/shaka` in Claude Code and Antigravity) to open in a fresh T3 Code worktree
thread rather than launching threads automatically.

```text
Prepare a Shaka prompt for that task with Ask
```

See [merge policies](working-with-shaka.md#choose-a-merge-policy) for Ask and `auto`.
Setting up towers or starting a batch does not authorize a deployment.

## Take over a stopped PR

When the chat that owned a PR has stopped and you want a new chat to finish it,
ask your repository tower:

```text
Take over PR #123 in a fresh Shaka chat. Keep Ask
```

Each PR has one chat writing to it, so the tower first shows you the current owner
from the PR's **WIP Details** and asks you to confirm it has stopped. Keep that chat
stopped: the new chat's check notices a different owner, not the old one resuming.

The tower then gives you a Shaka prompt to start in a new chat. Just before
claiming the PR, the new chat checks the owner in WIP Details again and stops if
it changed, such as when another chat has claimed the PR. The new chat stops for
your merge decision, even under `auto`, and a `hold`
[label](settings.md#mergehold_labels) already on the PR stays there. The tower
follows the PR and tells you the owner WIP Details now records, or that the
record cannot show the change.

In T3 Code, the tower links the current owner's thread instead. Once you confirm
that chat stopped and its worktree no longer holds the branch, start
`/shaka take over PR_URL` (`$shaka` in Codex) in a new thread yourself, adding
`Keep Ask` when you want it. That prompt skips the owner recheck and merge stop
above, so without `Keep Ask` the new thread follows the repository's merge
preference.

## Follow the work

```text
How is the work going? Show what needs my attention, with PR and chat links
```

A useful update combines the latest chat reports with the current PRs on
GitHub. It should tell you what changed and what happens next:

| Status | What to expect |
| --- | --- |
| In progress | What the chat is working on and what comes next, such as implementing the fix, then running tests |
| Ready for review | A PR with completed checks, review results, and evidence that the change works |
| Blocked | The specific problem, the chat handling it, and its next action; if it needs your input, the question and recommendation |
| Replaced by other work | A link to the replacement and a recommendation for the old issue or PR |
| Merged | The merged PR and any other work it unblocks |

A chat can handle some blockers, such as waiting for CI, without your input.
The update should distinguish those from decisions that need your attention.

Before merging, check [how the PR’s latest changes were verified and what remains
unverified](reference/pr-record.md#verification-results).

## Unblock dependent work

When a prerequisite PR merges, tell the RCT:

```text
PR #123 merged. Have the waiting chats update their PRs and recheck them
```

Those chats need to incorporate the merged fix, rerun their checks, and refresh
affected reviews and manual checks. Wait for their updated results before treating
the dependent PRs as ready.
Any outstanding security or business decision still needs to be settled.

### If your project shares one test environment

Some projects have a database or test server that only one chat can use at a
time. You can ask:

```text
Let the checkout fix use the shared test environment next
```

Let the current test run finish. The next chat must reserve the environment
using the project’s existing process before testing. Other chats can continue
work that doesn’t need it. Shaka does not include an environment scheduler.

## Decide what to merge first

```text
Which PRs should I merge first? Include PR and chat links
```

Expect ready PRs in recommended order, with a brief reason for each. List blocked
PRs separately, with the next action and the chat handling it.

The recommendation should weigh impact and readiness together. A tested fix for
lost orders may deserve attention before a development convenience. An urgent
PR that still needs a security review should name that blocker and the next step.

Here is an example response from an RCT in Codex:

![RCT response ranking PRs for merge attention, with links to each PR and its chat and a separate list of blocked PRs.](https://github.com/user-attachments/assets/6da53ac1-efad-4146-b334-ac8546a49144)

*Example snapshot: merge priorities first, remaining blockers below.*

Open a PR to review it, or its chat to ask questions. Merge one PR at a time.
After each merge, have the next chat recheck its PR against the updated base.
Under Ask, you decide whether each PR should merge.

Codex chat links open in your app; they are not public conversation shares.
