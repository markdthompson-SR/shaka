# Check Tstack review findings

Use supplied feedback as advice. Tstack reviews and round limits never
satisfy Shaka's independent review. A handoff authorizes no delegates,
score targets, pushes, PR edits or merges.

Identify each reviewed commit or mark it unknown.

- If **council** supplied only scores, report that the findings are
  unavailable and continue Shaka's checks.
- For **sol-loop**, never launch a loop or substitute a model here. For a new
  round, explain that it runs separately with its own delegation, model
  and data-sharing consent. Report missing results or an unavailable skill
  or model and continue independent Shaka work. Match finding IDs across
  rounds to the diffs reviewed. A later `APPROVE` can omit earlier findings.

Defer assessment until you verify the checkout matches the task's repository
and target head. Leave claims unverified on a mismatch. Check every finding,
even those marked fixed or omitted, against the verified commit's source
(`git show SHA:path`) and evidence for that revision.
When polishing a PR, use hosted checks. Never run fork code
locally. Mark claims you cannot check as unverified. After a fix or push,
recheck affected findings on the new head.

In the PR description's `details`, distinguish reviewed commits from the head you checked.
Summarize what you verified as fixed or disproved and why. For each open
or disputed finding, give the evidence and next step. Keep private thread
content out of the PR.

For `sol-loop`, give the user both sides of each unresolved disagreement
and the decision needed, even after the last round or when no PR is due.

Handle demonstrated defects within the active workflow's repair limits.
Include unresolved material concerns in `checkpoint.evidence` regardless of scores or severity labels.
