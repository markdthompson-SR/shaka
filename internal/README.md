# Development records

Shaka maintainers use these public records to track decisions, requirements, and
evidence. For setup, see the [product guides](../docs/README.md).

- [Requirements and acceptance](requirements.md). Original scope and remaining evidence.
- [Coding-environment trials](coding-environment-trials.md). Observations from individual trials, with dates.
- [Test fleet](fleet.md). Repository adoption and migration evidence.
- [Local evaluation proposal](local-evaluation-proposal.md). Proposed experiments.
- [Eval and release-gating decision record](adr/0001-eval-and-release-gating.md) — proposed comparison design and execution-layer spike.
- [Install locations and no-compatibility decision record](adr/0002-install-locations-and-no-compatibility.md) — accepted install defaults, worktree refusal, opt-in updates, and no backward compatibility before 1.0; not yet shipped.
- [Configuration walkthrough decision record](adr/0003-configure-walkthrough.md) — accepted `configure` entry, settings and prompt reports from Ruby, and migration-flow settings PRs; not yet shipped.
- [Per-machine reviewers decision record](adr/0005-per-machine-reviewers.md) — accepted quieting of reviewer setup warnings that selection never needs, and an optional per-machine reviewer list with model and effort; not yet shipped.
- [Walkthroughs on request decision record](adr/0007-walkthroughs-on-request.md) — walkthroughs on request by default, offered at handoff, with `always` to keep one on every PR; implemented in #1186.
- [Companion skill points decision record](adr/0009-companion-skill-points.md) — proposed skill points in the procedures that load when a task reaches them, where ShakaPerf, pstack, and AI Hero skills are suggested by default; a packaged `use` entry, once a study supports it, applies only after the repository or machine turns the pack on.
- [PR retrospective decision record](adr/0010-retrospective-over-merged-prs.md) — proposed PR record report beside `timings report`, and a retrospective across merged PRs that reads it.
- [Companion skill results decision record](adr/0011-companion-skill-results.md) — optional `companion_results` description list with commit and stale checks, shipped in #1250; amended on 2026-11-26 with countable outcome fields.
- [Phase loading decision record](adr/0012-load-workflow-phases-on-entry.md) — deferred on 2026-11-25: a startup workflow of Intake, Plan, Always, and Code quality at 35% to 37% of today's tokens, with later phases loaded by `shaka workflow --phase`. The record lists the review findings and a smaller first step; not shipped.
- [Experiment index](../eval/README.md). Retained repositories, outcomes, and the next proposed case.
- [Review outcomes](review-outcomes.md). Proposed record of review decisions and later assessments.
- [Improving Shaka](improving-shaka.md). How maintainers investigate workflow failures.
- [Documentation structure](documentation.md). How to organize guides around what users need to do.
- [Rendering preview](rendering-preview.md). How an agent shows a rendering change on its own PR.
- [Conditional workflow loading](conditional-workflow-loading.md). Bounded extraction and comparison with Ponytail's structure.
- [Startup token cost](startup-token-cost.md). Token counts for Claude and Codex, a release-time log, and a comparison with other skill libraries.
- [Predecessor retirement](retirement.md). Remove this temporary migration record once it meets its acceptance conditions.
