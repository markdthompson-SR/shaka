# Take over work in T3 Code

Use Tstack’s `takeover` advice to separate the original goal from the prior
implementation and identify contributors. Treat any supplied handoff as
context. Recover the facts directly without requiring Tstack. Shaka owns all
writes. If asked to [polish](finish-pr.md) this chat’s own non-Shaka PR,
follow that procedure without transferring ownership.

If given a thread, use `t3_thread_read` to recover the goal, corrections and
outstanding findings as context. Match the repository, branch and commit to
live Git and PR state. If the head changed, inspect the difference and resolve
conflicts with the handoff before writes. An idle thread or matching GitHub
login cannot confirm a transfer.

Before writes, require maintainer confirmation that the previous owner
stopped or handed over. If the target is unclear, ask which work to continue.
For a replacement request, stop and offer an in-place handoff.
Preserve reachable local work as in [PR recovery](delivery.md#recover-an-unfinished-pr).
Record unreachable work as unknown.

## Identify the work

When given a branch or a thread without a PR link, find the PR before writes.
A slug can miss an exact branch. Read the live `refs/heads/BRANCH` SHA
from origin’s verified push repository. Page through all open PRs in the
confirmed PR destination with `pull_request_list`. For matching branch names,
use Shaka’s `pr` to compare `headRepository`, `headRefName` and `headRefOid`
with the push repository, branch and SHA. Stop on incomplete, ambiguous or
conflicting results and ask for the PR link.

Without an open PR, report what you found and return the maintainer to
the original chat and checkout. Stop before branch acceptance or publication.

Before accepting any PR or writing, confirm it remains open, outside the
merge queue and free of pending auto-merge. If a merge is pending or its
state is unknown, warn that it could still land and pause for the maintainer.
Leave settings unchanged. Once confirmed, follow Intake’s `claim` and PR
recovery through the new WIP owner tag and takeover reply.

## Preserve credit

Preserve Git authors and co-author trailers. Credit contributors in the PR
description. Keep private thread details out.

For a squash, Shaka carries trailers from commit messages. Use only
identities verified for publication by the contributor or already public
in their commits. Add missing `Co-authored-by` trailers to an already
needed follow-up commit before validation. With no edits due, leave the
branch intact and include missing trailers in the proposed squash body.

Before a ready checkpoint or handoff, verify every contributor’s credit
against what will survive the merge.

- For rebase and merge-commit queues, check the authors and trailers of
  the surviving branch commits.
- For a squash queue, check what its defaults include. An empty body drops
  trailers and branch messages omit credits added only to the proposed body.
- For a squash outside a queue, preview the checkpoint body read-only.
  From the trusted installation’s `lib`, require `shaka/post_implementation`
  and use `Shaka::SquashMessage.for(Shaka::GitHub.new(repo, number), content).body`
  with the verified PR and parsed squash JSON. Check each expected trailer
  appears once with `git interpret-trailers --parse`. The standalone
  `squash-message` command publishes.

If credit is missing or uncertain, stop before readiness, enqueueing or
merging, even under Auto. Ask the maintainer how to resolve it. For a manual
squash outside a queue, prepare one corrected title and body with all verified
contributors in a single final trailer block. Parse it again and give the
verified text in the decision request. Keep the hold while the checkpoint
would offer a conflicting message. Recheck the resolution before continuing.
Recheck the effective message source and credit immediately before submitting
a merge or enqueue request, even at the same head.
At a ready manual squash outside a queue, tell the maintainer to use the verified message
and check the trailers before confirming on GitHub.
