# Stall check

Follow this procedure when the user asks which open PRs have an agent that went quiet.

1. Run the saved helper's `stalls OWNER/REPO` for the verified repository. Pass
   `--quiet-hours N` or `--check-wait-hours N` only when the user names a threshold.
   The command needs GitHub's GraphQL API, which Claude Code cloud sessions refuse;
   when it fails that way, ask the user to rerun the check from a local session.
2. Report each entry under `stalled`: the PR link, `quiet_since` as the last agent
   activity the check found, and `state`. Read `likely_cause` as follows:
   - `unfinished_work_recorded`: quote `unfinished_work` exactly as WIP Details
     recorded it, as the whole cause the check knows.
   - `interrupted`: the agent's session ended.
   - `unknown`: nothing in WIP Details explains the silence.
3. An entry whose `evidence_incomplete` holds a reason, not `null`, is a possible
   stall: say so and name the reason. List `unrecognized_stops` as PRs to check by
   hand. Report the `skipped` counts, which include forks the scan does not judge.
4. For each stalled PR, offer the user its resume step: open the owning chat, or take
   it over as [recover an unfinished PR](delivery.md#recover-an-unfinished-pr) describes.

## Post alert comments

Add `--post` only when the user asks for alerts on the PRs. It writes public
comments under the user's account, so confirm the repository first. Each account
keeps its own alerts, so post from one account and run one `--post` at a time;
otherwise a PR can get two alerts for one stall.

`--post` clears this account's earlier alert only when the check finds activity
newer than the alert, or WIP Details records a deliberate wait: awaiting merge
approval, awaiting answer, or paused. A stall that starts after the last alert,
with activity in between, clears that alert and gets a new comment. For an entry
whose `evidence_incomplete` holds a reason, a PR in `unrecognized_stops`, or a PR
whose note is gone or unreadable, it leaves the PR's comments untouched.

Exit status 1 with `post_errors` means some writes failed; the rest of the report
still holds. Report each failed PR. On a PR with more than 2,000 conversation
comments, any alert lookup fails, even when there turns out to be nothing to change.

## Limits to mention when they apply

- GitHub does not record which edits and comments are the agent's. The check
  counts description edits not made by a bot, the head commit's date, and
  Shaka-format comments, review-thread replies, and walkthroughs from accounts
  with write access.
- A commit counts from when it was made, not when it was pushed.
- The command reads only open PRs, so an alert on a PR closed while flagged stays.
- A WIP Details note edited out of shape counts as no note: the PR is skipped
  under `no_wip_details`, and any alert on it stays.
- Reading commenters' permission needs collaborator read access. Without it,
  recent comments stay unverified, so more stalls come back uncertain.
