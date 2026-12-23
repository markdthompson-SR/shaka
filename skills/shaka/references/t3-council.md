# Check Tstack council findings

Use the supplied feedback as advice. A handoff authorizes no new delegates,
score targets, or PR edits. Council output never satisfies Shaka review.

Identify the commit the council reviewed, or mark it unknown. If you have
only scores, report that the findings are unavailable and continue Shaka's
checks. A score says nothing about which bugs remain.

Check each finding against the current head, even if the council marked it
fixed. In Finish, use source inspection and hosted evidence. Never run fork
code locally. Mark claims you cannot check as unverified. After a push,
recheck affected findings.

In the PR description's `details`, distinguish the council revision from the head you checked.
Summarize what you verified as fixed or disproved and why. For each open
or disputed finding, give the evidence and next step. Keep private thread
content out of the PR.

Handle demonstrated defects within the active workflow's repair limits.
Include unresolved material concerns in `checkpoint.evidence` regardless of scores.
