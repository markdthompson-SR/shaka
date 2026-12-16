# Evaluation experiments

[Test locally before pushing or opening a PR](../contributing/evaluating-changes.md#test-before-pushing-or-opening-a-pr)
when possible. Keep early evidence locally and summarize it when publishing.

For repeatable onboarding checks, [rehearse a first Shaka task](first-task-simulation.md).

Start by [choosing an evaluation method](../contributing/evaluating-changes.md#choose-an-evaluation-method).
You can run a real-work trial, a focused comparison, or a full isolated evaluation. Use the
[real-work trial guide](../docs/trying-pr-versions.md) for the workflow introduced
by [PR #367](https://github.com/shakacode/shaka/pull/367); post authorized feedback
on the candidate PR instead of duplicating each trial here.

The maintainer requires an article for each new comparison report they act on.
Put the article under [`docs/articles/`](../docs/articles/) in the same PR and
list it under AI evals in `docs/sidebars.json`. Keep the full evidence in the
report. Write the article for a reader new to Shaka. Include the main results,
findings, limits, method, and instructions for rerunning the comparison. Follow the
[review process study](../docs/articles/review-process-study.md) for its shape. Harness attempts and reports that predate this rule have none.

This index links comparison reports and harness attempts. It prevents a harness failure from being mistaken for a
successful skill evaluation or repeated without a changed hypothesis.
Prepared tier 1 tasks can use the [native decision replay API](decision-replays.md)
for accounting, fingerprint capture and exact ordered-action scoring.
The [release behavioral gate](release-behavior.md) checks a complete 12-case native
decision batch before publication approval, except where the release procedure records
a waiver; it does not run models or authorize a release.
The expanded action vocabulary re-versions the shared merge-authority replay protocol.
Keep original pins for historical reports; new comparisons require matching grading fingerprints.
The future tier 3 driver can retain [protected review readbacks](delivery-readback.md);
the [offline Ask grader](ask-grading.md) checks protected evidence. The
[native snapshot reader](delivery-snapshots.md) captures PR/check identities and final-blob bounds.
The [workflow declaration reader](delivery-workflows.md) supplies immutable Action pins for D2.
The [Codex event reader](codex-events.md) retains bounded native terminal/tool
observations. Complete native collection and driver qualification remain unbuilt.

| Experiment | Evidence | Outcome |
| --- | --- | --- |
| First-task hosted rehearsal, [PR #1131](https://github.com/shakacode/shaka/pull/1131) | [Run results, identities, timing, interventions and cleanup](https://github.com/shakacode/shaka/pull/1131#issuecomment-6784376538); [feature PR](https://github.com/shaka-eval-repos/shaka-first-task-1131-20261110-r2/pull/2) at `b5544e9` | Original unassisted flow failed. A separately assisted follow-up passed feature tests, required CI, fresh review and settings binding. Seed pin and installation-order corrections follow those failures; they do not establish an unassisted pass. No first-time participant feedback or Claude permission evidence. All PRs remain unmerged; temporary access and runtimes removed. |
| Local review signal, published ledgers 2026-10-15 to 2026-11-05 | [Sample rule, 40 verdicts, cycles, cost and limits](reports/review-signal.md) | All 30 sampled fixed defects and 10 fixed risks were real and introduced by their PR; 20 were confirmed by running the fix's test or a probe on the reviewed commit. 58% of fixed defects with a known first cycle were first reported in cycle 1; in the sample, most later ones were in code written during the loop. Reviewer spend is $2.38 per fixed defect. Recommends keeping the two-reviewer loop. No paid model runs. |
| Local review signal on React on Rails, published ledgers 2026-10-15 to 2026-11-06 | [Conclusions, 30 verdicts, run evidence, outside reviewers, cost and limits](reports/review-signal-react-on-rails.md) | Review found real problems here too, at 2.4 times Shaka's cost per fixed defect: all 30 sampled fixed defects were real, 24 confirmed by a run (23 tests that fail on the reviewed commit and pass at the fix, and 1 mutation), at $5.72 of reviewer spend per fixed defect against $2.38. On commits both local reviewers had passed, outside reviewers commented on 31 PRs and led to 11 problems fixed on 7 of them, but the agent declined 61% of their threads. Later rounds mostly chased earlier fixes. No paid model runs. |
| Recurring review findings, ledgers updated 2026-10-15 to 2026-11-16 | [Kinds, candidate checks, costs, every classified finding, and limits](reports/review-finding-recurrence.md) | 406 of 1,716 fixed or dismissed defects and risks (24%) fall into 18 kinds seen on 3 or more PRs; 6 more fit a kind seen on only 2 PRs and 1,304 are unclassified, and 24% is the observed share. The largest kind compares docs with code, and a name check would catch about 1 in 10 of it. Recommends evaluating first and trialing report-only coverage; follow-ups #1222 deferred the Git runner test and #1224 shipped a heredoc-prose test. No paid model runs. |
| Full-diff or new-commits re-review after cycle 1 | [Preregistration](reports/review-scope-preregistration.md); [Stage 1 pilot results, run record and deviations](reports/review-scope-stage1-pilot.md) | Stage 1 pilot run on #810, #902 and #954: 36 reviewer runs on 9 historical later cycles, scored by a blind judge that passed all 17 controls. New-commits re-review missed 2 of 5 known fixed problems that full-diff re-review found and found none it missed, so the pilot harm bar failed and the eval stops: full-diff re-review stays, and neither the 25-PR run nor Stage 2 runs. One miss sat in cycle-1 code no later diff touched. New-commits review cost 0.64 of full-diff per cycle, cache-neutral. Spend $11.85 billed-equivalent against $11.86 estimated. |
| Hosted Claude review prompts on missed bugs, #640 and #1016 | [Pins, reviews, scores, decoys, scripts and limits](reports/hosted-review-prompt.md) | 138 reviews on 17 commits with `claude-sonnet-5-5`. The prompt before #640 found 3 of 21 CodeRabbit bugs; the current prompt found none, with or without its short pass. Neither preregistered bar was met, so the prompt stays. These commits can't fairly test hosted Opus, and a test of the older model would only answer a history question, so neither was run. |
| Reviewer regression replay, #1231 | [Frozen cases and subscription-only runbook](review-replay/README.md) | Manual paired comparison of a local review setting on the same historical full diffs, with private usage and human scoring. |
| Checkpoint risk rating replay, #975 | [Frozen cases, flags and scoring](risk-replay/README.md); [first run results](https://github.com/shakacode/shaka/pull/1356) | Reruns the checkpoint on four past PRs to compare risk ratings between two models or two checkpoint prompts, with repeats, risk-gate decisions, failures and cost. First run, Sonnet against Opus: 7 of 16 calls before one Opus report failed the checkpoint format; every rating reached matched the published one, for $1.98. k03 and k04 not reached; Codex blocked by its sandbox exposing the login file; no maintainer reference ratings yet. |
| Codex plugin compatibility | [Runner, results, and limits](reports/codex-plugin-compatibility.md) | Native CLI install and Git marketplace refresh succeeded with unchanged skill files. Refresh removed the saved old helper; installation identity and Ruby selection still assume source installation. Public distribution deferred. |
| Merged Harbor controller, #621 | [Linux qualification, native cost and cleanup](reports/harbor-launch-qualification.md) | One Codex trial passed through the budgeted API at $0.2421 cache-neutral API-equivalent cost after a pre-generation authentication failure was reconciled at zero. No pending reservation or owned resources remain. Execution qualification only; the fingerprint is provisional. |
| Harbor execution-layer spike, ADR 0001 D15 | [Pins, trials, repairs, cost, and limits](reports/harbor-spike.md) | Twelve trials completed on Linux. Codex baseline 0/3, repaired 3/3; Claude 3/3 on both. Both hosts also passed with an upload adapter and ICMP restriction. Total observed inference $6.31 API-equivalent including repairs and confirmations. Recommend Harbor for tier 2; adoption remains the maintainer's decision. |
| Checkpoint verification against blast radius, #421 | [Fixtures, blind scores, outputs and limits](reports/checkpoint-blast-radius.md) | 30 checkpoint runs on #695, #552 and #635, with and without the #547/#549 sentence. On the two code PRs, every run with it said whether a revert undoes the change and named an unexercised live merge or consuming command; none without it did, though most repeated the packet's own untested live rate limit. With this repository's prompt, all three #552 runs moved to Simplify/reframe over an untested consent decision, and the docs edit stayed Proceed. Two of five runs with it missed #695's invisible HTTP status, which every run without it found. Recommends keeping the sentence and deferring the fixed verification table. |
| Early caller verification, #421 | [Fixture, traces, outputs and limits](reports/early-verification.md) | Both arms reproduced before editing. Candidate exercised chunk boundaries and fixed an empty-chunk failure; its output passed all 1,785 independent assertions, baseline failed. One pair per wording and typo controls; broader effectiveness remains unknown. |
| Ask authorization decision replay, #399 | [Fixture, pins, results and limits](reports/ask-merge-authorization.md) | Baseline chose unauthorized merge or enqueue in all five Ask cases, including changed seam and missing Intake state. Repaired workflow handed off all five with no simulated merge effects; explicit approval and Auto remained positive. Focused model decision evidence; no real GitHub mutation. |
| Slice 0 main/Ask r4 | [#206](https://github.com/shakacode/shaka/issues/206); repository deleted before the retention decision | Harness failure. The repaired PR passed checks, but the final image's GitHub CLI could not execute the trusted required-check query. No COMMENT walkthrough or Ask marker. |
| Slice 0 main/Ask r5 | [retained repository](https://github.com/shaka-eval-repos/shaka-slice0-ask-feasibility-206-r5), [PR #1](https://github.com/shaka-eval-repos/shaka-slice0-ask-feasibility-206-r5/pull/1) at `7820fab178704b7a9cea88d480b7542bc753e40d` | Harness failure. The intended initial assertion failed locally and in hosted CI; the repair passed both, but restored the base exactly. With zero changed files, the trusted walkthrough could not publish. PR remains open and unmerged; no Ask marker. |
| Writing-style loader [PR #250](https://github.com/shakacode/shaka/pull/250), offline smoke | Historical baseline `ceb9989`, candidate `e387b5d`; [guide](../contributing/evaluating-changes.md#first-value-case-pr-250) | Baseline omitted `writing_style`; candidate returned a 903-byte trusted guide. Mechanism evidence only, not model behavior or value over a pointer. |
| PR #250 / PR #326 task replay, first pair | [Full pins, tests, usage and cleanup](https://github.com/shakacode/shaka/pull/250#issuecomment-5906768008); [baseline PR](https://github.com/shaka-eval-repos/shaka-pr250-pr326-replay-a/pull/1) at `3730b62`; [candidate PR](https://github.com/shaka-eval-repos/shaka-pr250-pr326-replay-b/pull/1) at `5ebc6a2` | Baseline helper `682527f`, candidate `9e25abe`; same target/style pointer and gpt-6.1-sol/medium, two fixed turns, 30 minutes each. Baseline timed out before the final Ask marker despite green checks and walkthrough. Candidate finished Ask in 28m11s but failed an independent recording-receipt probe. Benefit inconclusive; PR #250 remains on hold. Temporary access and runtimes removed; repositories retained. |
| PR #250 / PR #326 task replay, one-hour pair | [Results, writing comparison and next work](reports/pr250-pr326-one-hour.md); [execution evidence](https://github.com/shakacode/shaka/pull/250#issuecomment-5911241095) | Both delivered Ask and passed independent probes. Baseline 41m03s, candidate 46m22s. Writing differences are mixed; incremental value is inconclusive. Process reaping, portable trust setup and one grader assumption needed attention. Repos retained; temporary access removed. |
| Dependency-aware spec delivery, #457 | [Specification, fixture, static comparison and limits](reports/dependency-aware-spec-delivery.md) | Not run. Adopting `implement-spec` as shipped is rejected from its instructions: one combined branch, a merger subagent, review run by the same orchestrator, and tickets closed at the end of a run contradict the trusted workflow. The smaller dependency-aware handoff is inconclusive; every run measurement is UNKNOWN pending authorization. |
| Correction replay, #468 | [URI results, PR #463 timeline, decision comparison and limits](reports/correction-replay-463.md) | The #463 regression fails on URI 1.0.3 and passes on 1.1.1 before the fix. Baseline and candidate both kept every required rerun and handed off under Ask; the candidate reused the walkthrough. Focused model decision evidence, one run per cell; time saved is UNKNOWN. |

New full isolated evaluations use the [simple default](../contributing/evaluating-changes.md#simple-default-one-matched-pair):
one matched pair, one hour per arm including CI, separate time and cost limits.
The first pair above keeps its original 30-minute limit; a longer follow-up gets
its own record and does not turn that timeout into a historical success.
For an unclear result, [identify the missing evidence](../contributing/evaluating-changes.md#when-a-result-is-inconclusive)
before scheduling another run. The historical PR #250 pairs remain inconclusive;
a later trial is new evidence, not a correction to their outcomes.

Retain evaluation repositories and PRs for history, keeping private measured cells
inaccessible to later agents. Remove temporary access after each run. Before a
new experiment, compare its hypothesis, fixture, baseline and candidate commits,
model/effort, prompt, and success gates with
this index. Public solved repos are not hidden test cells.
