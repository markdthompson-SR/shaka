# Verify documentation changes

Correct links, rendered pages, and passing code tests catch mechanical problems.
They do not show that someone can find an answer, understand it, or act correctly.
Line counts and token budgets constrain size; they do not establish usefulness.

Before a substantial rewrite, name the audience and a few tasks the document must
support. Map important removed instructions to their new destination, or explain why
they are no longer needed. Preserve direct routes to common tasks and existing anchors.
A shorter page that hides an essential answer is a regression.

Give people and agents separate entry points. Keep one maintained source for each
rule. Put goals, choices, examples, and recovery in the human guides. Put execution
order, when to read each reference, authority, and stopping conditions in the skill.
Take repository-specific commands from the
fixed `.agents/shaka/bin/` scripts. Take human-set constraints and repository context
from `AGENTS.md`. When agents use a human guide as part of the product, test that route too.

| Reader and task | Useful evidence |
| --- | --- |
| A person wants to control merging | Starting at the README, finds the merge choice and explains what Ask and Auto authorize, including required approvals. |
| A person wants to install and complete a first task | Follows the guide in a fresh session through a PR; record missing steps, wrong turns, questions, and corrections. |
| A maintainer needs help with review, usage, or upgrades | Finds the named guide from the entry page without knowing filenames or searching the repository. |
| An agent follows the procedure | In an isolated trial, takes the correct actions for a bounded task: preserves review-only scope, points an Ask-ready PR at GitHub merge, and respects Auto's required gates. |
| An agent consumes a rewritten guide | Completes the same representative task with the old and new guide; compare omitted requirements, incorrect actions, interventions, and available usage. |

Give a trial reader the document's normal entry point and task, without extra hints
from its author. Observe what they do and ask them to explain their next action.
An author's walkthrough or another model's prose review can find defects, but is not
a substitute for an observed fresh-reader result. An agent trial does not prove human
readability; a human review does not prove agent execution. Label each kind of evidence.
Use a human trial when making a human-usability claim and an agent trial when changing
execution instructions. Repeat ambiguous agent results before claiming reliability.

Match the effort to the change. A typo or repaired link needs a focused check; a
reorganization needs task-based navigation review; changed procedural instructions
need relevant behavior trials. For comparisons, hold the task, starting state, and
agent model/settings constant where possible. Report the tested revision, reader type,
result, corrections, and evidence gaps on the existing PR. Treat token savings as
secondary to correct task completion and human attention. Do not add wording tests
or infer success from the document's length.

To give a contributor a reusable verification prompt, point them to
[Choose checks that match the change](https://github.com/shakacode/shaka/blob/main/docs/pr-verification.md#choose-checks-that-match-the-change).

## Skip code validation for documentation-only changes

Use this procedure for later documentation-only updates on an existing
same-repository PR with prior validation evidence. Use Verify's normal
validation commands for the first version and for fork PRs.

Carry forward a passing result that qualified as repository validation on the
original head under its original trusted settings. Check saved verification or
run `evidence verify` for the original head and trusted ref with the saved
validation result. Check its validation entry for `bound` and a successful
exit. The earlier review is irrelevant to this eligibility check. A focused
run with command arguments cannot qualify. A failure can carry forward under
an explicit maintainer acceptance that still applies. For any other result,
use normal Verify, including its base-failure procedure when applicable.

1. Inspect the complete change, including file modes, both sides of renames,
   and staged, unstaged, or untracked work intended for the commit. Treat
   changelogs and ordinary prose as documentation. Use normal validation for
   executable content, test fixtures, agent instructions, build inputs, and
   settings, even when stored in Markdown.
2. Refresh the target branch and verify its current commit. Update a branch
   that is behind before comparing. Use normal validation if you cannot
   verify the target or its ancestry. Compare the proposed head to the last
   head with validation evidence. If the base moved, compare each head's
   patch against its own merge base with the target branch. Confirm that the non-documentation
   parts match and inspect the documentation delta. Check incoming changes to
   the behavior, validation command, settings, and other check inputs. Refresh
   evidence only for checks those changes affect. If the scope is unclear,
   use normal validation.
3. Limit checks for the documentation delta to relevant lint or other
   documentation checks. Complete any validation still owed for existing code
   changes and run repository-required checks, including any required tests
   for the changed docs. When the same limitation still applies, carry the
   accepted failure forward without a rerun or a new decision. For example,
   check that a missing external test environment is still missing. Keep the
   original result, rationale, and any remaining limits on the PR. An expressly
   head-limited decision or a changed acceptance condition follows the
   [base-failure procedure](base-validation-failure.md).
4. When validation binds to the current head, use Verify's normal publication.
   When carrying it forward, record the original outcome and tested revision
   and the documentation checks in the description's evidence. Before pushing,
   use `evidence bind` for each current review or record a permitted skip.
   Recover missing reviews using the [review guide](local-review.md#run-the-review-loop-with-a-ledger).
   In Explain, after confirming the live PR head and publishing its review,
   link that comment as **Code Review**. Publish the description without result
   flags. Include the saved review usage records in `usage.records`.
   Readiness requires applicable prior validation, current review evidence or a
   permitted skip, and required hosted checks for the current head. Always-on
   security and trust checks and merge authority still apply.
