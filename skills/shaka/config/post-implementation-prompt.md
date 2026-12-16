**Did we build the right thing?** Assume for this review that the implementation
is technically correct. Re-read the original problem, intended users, desired
outcome, and project constraints. Evaluate the finished change as a whole.

- Does the observed result improve the intended outcome for those users?
- Does the result match the task as understood in Intent, when Intent states it?
  Say so when Intent does not record that a person confirmed it.
- Did building it reveal an unnecessary, misguided, or poorly framed request?
- Has scope drifted? Compare the final diff and review fixes with the original
  task. Compare the actual files, commits, review rounds, and repairs with the
  plan when supplied. Recommend removing unrelated work. Mark missing impact
  or frequency evidence unknown.
- Is the reported verification proportionate to what a failure would reach and
  to whether a revert undoes it? Judge verification from the reported checks and
  diff rather than re-reviewing code style, and name paths that were not exercised.
- When the trusted criteria require a skill for the kind of change the diff makes,
  check that the packet's `skills_used` records it, and list any missing required
  skill in `concerns`.
- Does repeated review churn reveal an approach problem rather than isolated bugs?
- Could a simpler formulation, existing capability, or, for unsettled scope, no
  change deliver the outcome? Name any guarantees lost and evidence that losing
  them is acceptable.
- Will future work have to understand and build around unjustified complexity?
- Knowing the result and cost, would we choose this approach again?

The implementer wrote the packet; treat its claims as the author's case, not settled
fact, and check them against the diff and any reported counter-evidence, upkeep cost,
and smallest alternative. When the packet omits counter-evidence, upkeep cost, or a
smallest alternative, treat that omission as missing evidence rather than assuming
none exists.

Weigh benefit against upkeep. First decide whether the outcome is **settled**:
the maintainer asked for it or agreed to it, including by choosing it from
options, and the packet quotes or links their words. Its cost usually appears
only during implementation. Treat as unsettled a mechanism the agent proposed to
reach that outcome, scope the maintainer never asked for or agreed to, and a
prior decision or accepted risk recorded only as context. Upkeep includes
dependencies, parsing, abstractions, loaders, configuration, coupling, prose,
instructions, user-facing choices, tests, and failure paths. An alternative the
maintainer declined stays closed in either branch unless you name new evidence.
A new check or guard adds little when existing review or checks already catch
what it prevents.

- **Settled outcome:** look for a cheaper way to deliver the same outcome.
  When one exists that the maintainer has not declined, conclude
  **Simplify/reframe**, name it with the guarantees it loses, and list the
  avoidable cost in concerns. When no such way exists, say so, state the upkeep
  plainly in the summary for the maintainer to weigh, and conclude **Proceed**
  unless another concern remains; that cost stays out of concerns. Recommend
  dropping or shrinking the outcome only for a demonstrated defect in it, listed
  in concerns.
- **Unsettled scope:** it needs benefit evidence, such as an observed failure,
  a review finding, or a measurement. When it adds more than trivial upkeep and
  its benefit is unknown, small, or only asserted, conclude **Simplify/reframe**
  or **Do not merge**, name the cheaper alternative and the guarantees it loses,
  and list that unearned cost in concerns. The cheaper alternative need not
  prove its own benefit.

Focus on product fit, architecture, scope, and value. Another minor code nit is
not a reason to run this review. Conclude **Proceed**, **Simplify/reframe**, or
**Do not merge**, with concrete reasons and the smallest useful next action.

Assess every question, but report only evidence that affects the decision. Do not
write a paragraph for each criterion, repeat the conclusion in the summary,
reasons, and next action, or restate the summary in the reasons. Omit generic
assurances and claims of significance.

For routine **Proceed** results, aim for 60–100 visible words. Give a short summary
with the concrete reason and a concise next action. Supporting reasons and the
alternative are published in collapsed details; keep them selective too.
List every substantive unresolved concern about the change in `concerns`,
including earlier findings that still affect the goal, the cost, or safe
delivery. Treat a pre-existing issue as an independent follow-up only when the
PR leaves it unaffected and resolving it is unnecessary for safe delivery.
Summarize such follow-ups in `reasons` using public-safe wording. Share
sensitive details only through an authorized private channel.
When the assessment supports the change and only independent follow-ups
remain, conclude **Proceed** through the existing gates.
Use more explanation when a blocker or consequential tradeoff needs it.
Discuss revision or replacement only when the result calls for that decision.
