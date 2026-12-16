# Hand off a PR that requires QA

Follow this when intake recorded that the task requires QA. Wait for the PR to leave draft and
for required checks, reviews, and other blockers to clear.

1. Run `handoff OWNER/REPO NUMBER --qa-required --head SHA --root DIR --ref TRUSTED_SHA`.
   If it reports `requiredLabelsPending`, run `attention OWNER/REPO NUMBER --state qa --head SHA
   --root DIR --ref TRUSTED_SHA`. If merge or merge attention finds missing approvals,
   refresh the handoff and use the same wait. When a review waiver was authorized for
   this head, pass the same `--review-waiver REASON` to both commands.
2. Name the pending approval labels in WIP Details and leave them for the QA approver to
   apply. Keep `awaiting-qa`. `pr watch` cannot wake on approval labels, so name who will
   resume the task after QA and give them the Shaka invocation with the PR URL.
3. On resume, refresh the head and verify the approvals with `handoff`. When approval is
   current, clear the QA wait with `attention --state none --root DIR --ref TRUSTED_SHA`
   and continue under the task's existing Ask or Auto authority.
