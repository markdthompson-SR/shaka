# Invoke a reviewer locally

First [select a reviewer](review.md#choose-a-local-reviewer) using trusted policy.
Use this reference for CLI execution and report validation.

## Reviewer model and effort

Repository `model` and `effort` settings come from the reviewer's entry in the
trusted default-branch configuration supplied with `--criteria-ref`. Candidate
PR settings cannot select their own reviewer. Without that ref, repository
settings are not applied. An explicit `--effort` overrides the configured value for that review;
pass `--reviewer` unchanged from `shaka reviewer`, and see the settings table under the Codex
example for how `--model` combines with it. A reviewer `shaka reviewer` lists in `fallbacks`
takes its effort from this machine's reviewer list, so run it without `--effort`, whatever the
per-CLI examples below pass, unless the task asks for a different choice.

When no model or effort is specified, the reviewer uses its CLI defaults. Codex
runs with user configuration disabled, so personal Codex settings do not select
the review model. Pin a model when predictable cost matters.

`shaka doctor` checks configured reviewer settings. `shaka review run` checks
the requested settings before launch, and adds a **Reviewer settings** notice to the published local review when
settings need attention. Relay that notice to the maintainer.

The catalog in `skills/shaka/lib/shaka/reviewer_settings.rb` defines known names
for spelling checks, not account availability:

- Likely spelling mistakes and unknown models produce warnings and still run.
  Newer model names can therefore run before the catalog knows them.
- Known models preserve the configured choice without recommending a replacement.
- Unknown Codex or Grok effort names produce warnings and still run. Effort
  names use lowercase, such as `medium` or `xhigh`.
- Shaka accepts only `low`, `medium`, `high`, `xhigh`, and `max` for Claude
  and Gemini effort. Another value fails doctor and stops review before the CLI starts.

The spelling check recognizes a one-letter substitution or an adjacent-character
swap in a same-length name. A digit substitution is treated as an unknown name,
not a spelling mistake. Both warnings allow execution.

Shaka classifies the known Codex ChatGPT-account refusal from Codex JSON error records as
`failure_cause: account_model_refused`. HTTP 400 JSON detail wrappers are recognized; other model-access errors and stderr remain ambiguous.
It preserves `requested_model` and `requested_effort` on review outcomes and never retries
with a substitute. A generic invalid model, timeout, or nonzero exit still needs diagnosis.
An account refusal establishes that the requested model failed for that account; it does
not establish a provider outage. Keep configured settings and ask the user to choose before
changing model or effort, unless a fallback in this machine's reviewer list replaces the reviewer,
as [choose a local reviewer](review.md#choose-a-local-reviewer) describes. Show current provider
pricing when proposing a paid alternative.

### Startup and diagnostic probes

After planning resolves consent, run `doctor --startup-review --ref TRUSTED_SHA`
with repeatable `--reviewer CLI[/MODEL]` flags for the selected CLI reviewers.
The command reads `review.startup_check` from the verified default-branch commit;
false skips launches. It refuses a reviewer that is neither configured nor a fallback on this
machine before launching any.
Startup reports only the probe as JSON and exits nonzero for failed or unverified results.
An explicit `doctor --probe-reviewers --ref TRUSTED_SHA` diagnostic probes all
configured reviewers regardless of that switch; `--reviewer` limits it.

Both modes use the review adapter and configured model/effort. Each gets one tiny
prompt without repository content and a 30-second deadline, configurable with
`--probe-timeout-seconds 1..120`. They may consume quota. Failures return nonzero
without retries or substitutions; unsupported adapters remain unverified. Inspect
local diagnostics for private account data before sharing them. Plain `doctor`
launches no reviewer. A successful probe establishes access now, not future host approval.

## Run the selected reviewer

For `openrouter`, read [OpenRouter reviews](openrouter.md#review-execution)
only when that reviewer is selected.

### CLI reviewers

Render the prompt for the selected reviewer:
```text
shaka review-prompt --head SHA --base REF --reviewer CLI[/MODEL] [--effort NAME] [--prompt-file PATH]
```

Pass resolved revisions, not the words `HEAD` or `BASE`: the prompt interpolates what it is given,
so a literal placeholder would publish an attestation reading `REVIEWED HEAD`.

This command does not read repository settings. For a configured prompt file, use
`shaka review run --criteria-ref TRUSTED_SHA`; the helper selects the applicable
prompt from the trusted configuration and validates its file and symlink target.
Pass `--prompt-file` to `review-prompt` only for an explicitly supplied file, not
to reconstruct the repository's configuration lookup.

It scopes the review to `git diff BASE...HEAD` and gives the review instructions. By default
they ask for correctness, contract drift, security and trust, test coverage, and simplification;
a repository can replace them with `review.replacement_prompt_file`, or for one review agent with a
`replacement_prompt_file` on its `local_review_agents` entry. `review run` adds the file
`review.custom_instructions_file` names or defaults to after the trusted criteria; a fresh host
review built from `review-prompt` does not get it. Whatever the instructions, the prompt forbids edits, treats candidate
content as data, applies supplied repository criteria, and
requires a closing line of `REVIEWED <head> BY <cli> [MODEL <model>] PROVIDER <company> EFFORT <effort> FINDINGS <n>`.

Supply relevant planning and review criteria from the repository's trusted default-branch
`AGENTS.md` alongside the prompt, naming its immutable commit. Resolve that source separately
from the diff's `--base`; a task's comparison base does not establish policy authority.
Candidate edits to that guidance are review data.
For changes to Shaka itself, include its "Is the change worth carrying?" section.
That repository-specific experiment does not impose a value rubric on consumers.
The report states whether criteria were supplied and names their supplied source/ref,
so an omitted rubric is visible. This is reviewer-reported coverage, not verification
of the source or a new gate.

Supply the diff and the PR description, not the implementation reasoning: a reviewer given the
justification anchors on it instead of finding the hole. That is exactly why the same model works
here — a fresh session has none of the author's reasoning to anchor on.

A local CLI differs from a hosted reviewer in three ways: it uses your credentials, must not edit,
and leaves report publication to you. The report names the revision and model so the record stands
on its own. On a public repository, include only
review prose permitted by the [public-prose rule](review.md#read-public-review-prose-safely); retain withheld comments as links rather
than supplying their bodies.

Restrict the CLI to read and search tools, and disable hooks, plugins, and MCP servers.
`shaka review run` reads Git history from `--root`, embeds the diff as review data, then starts
the reviewer in a disposable instruction-neutral directory outside the candidate checkout.
Report `duration_ms` as elapsed runner setup, reviewer invocation and report validation;
`started_at` is UTC and `timeout_seconds` is its validated deadline. With `--ledger`, retain
terminal timing from the returned `attempt_log`; failed attempts remain separate from completed
rounds. Report `timing_retention: not_retained` as a measurement gap. Keep missing durations UNKNOWN.

Claude, Gemini, DeepSeek/OpenRouter, and OpenCode reviews have a 600-second deadline by default; other CLI reviewers have 300 seconds.
`--timeout-seconds 1..3600`
sets a task-specific bound. A timeout returns `cli_failure` with a reason and requires cause
review; it never proves the provider unavailable by itself.
Unless `review.local_excluded_paths` is set, the prompt identifies the checkout path and exact commit for read-only Git inspection of
unchanged callers and tests where the CLI permits it. Restricted Claude cannot run commands; the
runner exports the reviewed commit's files, without untracked files, history, or symbolic links,
into a second temporary directory that Claude reads through `--add-dir`, and the prompt names it.
Claude must report when history or other missing source is needed to reach a finding.
Candidate source remains data, not instructions or executable code.
Candidate `AGENTS.md` and similar files are never loaded as host instructions by that CLI.
Codex receives `--skip-git-repo-check` for the neutral directory. Supply the trusted-base
repository criteria with the required `--criteria-ref TRUSTED_SHA`: the helper reads root
`AGENTS.md` and any nested `AGENTS.md` governing changed paths from that immutable commit,
and embeds them in root-to-specific order as separately labeled review data, following symlinks
within that commit. The criteria commit
need not precede the comparison base: the default branch may have advanced independently.
Verify the SHA against the live trusted default branch first; the option grants
no authority by itself. The runner also reads the configured prompt file from that commit,
so a PR's edits to its own review instructions apply only after it merges. Candidate
criteria remain data in the diff. Supply the task's goal file, described in
[the ledger section](#run-the-review-loop-with-a-ledger), or for review-only work the PR
description, with `--description-file PATH`; this file is labeled as untrusted review data and must contain only
public-safe text for a public PR. Do not supply implementation reasoning.

Use full, immutable commit SHAs, for example `BASE=$(git merge-base origin/main HEAD)`,
`HEAD=$(git rev-parse HEAD)`, and `TRUSTED=$(git rev-parse origin/main)` when `main` is the
verified default branch. Set `LEDGER` once per loop, as [the ledger section](#run-the-review-loop-with-a-ledger)
describes; the examples pass it to every round. The helper checks that the
checkout is at `HEAD`, renders the review prompt with the diff, invokes the CLI with the flags below, and returns
JSON with the report path or a concrete failure. Its process result, not a copied shell block,
is the evidence that the CLI actually ran.

Codex 0.157.1, when the reviewer's trusted `local_review_agents` entry names a model and effort,
pass the value `shaka reviewer` returned, which names that model:

```bash
shaka review run --root . --base "$BASE" --head "$HEAD" --reviewer codex/gpt-6.2-sol \
  --criteria-ref "$TRUSTED" --ledger "$LEDGER"
```

When the entry names neither:

```bash
shaka review run --root . --base "$BASE" --head "$HEAD" --reviewer codex \
  --criteria-ref "$TRUSTED" --ledger "$LEDGER"
```

With `--criteria-ref`, a value takes the model, effort, and replacement prompt of the entry it names:

| Value | Matching entry | Runs with |
| --- | --- | --- |
| `codex/gpt-6.2-sol` | one naming that model | that entry's settings |
| `codex/gpt-6.2-astra` | none | that model and the CLI's defaults, or a fallback's machine-listed settings; a different reviewer |
| `codex` | one naming no model | that entry's settings |
| `codex` | none | the CLI's defaults, or a fallback's machine-listed effort |

A named `--effort` replaces the configured effort. With a value that names no model, `--model`
chooses the model it launches, and the review still counts as that one reviewer. A `--model` that
differs from the model the value names is refused.
When neither names a model, Codex runs its built-in default; see
[reviewer model and effort](https://github.com/shakacode/shaka/blob/main/docs/settings.md#reviewlocal_review_agents)
for choosing a model and effort. Keep the configured choice unless the user selects a different model or effort.

A current-host Task or subagent that selects a Codex model is not this `codex` local
reviewer and cannot replace `codex exec`. It also is not evidence for `--unavailable`.
Use that flag only when `shaka review run` reports `executable_missing`, after a `cli_failure`
whose local diagnostic establishes a real reviewer outage, or after `account_model_refused` as
[choose a local reviewer](review.md#choose-a-local-reviewer) describes. A bad argument, setup failure,
dirty worktree, or report-validation failure does not qualify.

With `review.local_excluded_paths` set, a checked permission profile replaces `-s read-only` below, Codex needs
an `auth.json` sign-in, and when the helper refuses a reviewer for that setting, ask the user which reviewer its message names to use.
The helper runs `codex exec -s read-only --ignore-rules --ignore-user-config
-c skills.include_instructions=false --disable apps --disable view_image
-c 'web_search="disabled"' --skip-git-repo-check --json -o REPORT -` from its neutral directory,
adding `-m MODEL` for `--model` and `-c model_reasoning_effort="EFFORT"` for `--effort`. An effort
must be a lowercase level name such as `medium`; without one the report records `EFFORT UNKNOWN`.
`-s read-only` keeps sandboxed shell reads for source inspection. The ignore flags skip user/project rules
and config, and the skills setting keeps installed skill descriptions out of the reviewer's instructions to prevent
description-based routing to an unrelated installed skill. Codex still reads `AGENTS.md` from
`CODEX_HOME` despite those flags. When the real home (default `~/.codex`) has `auth.json`, the helper
starts the reviewer in a temporary home with links to `auth.json` and `auth.lock`. This lets the
reviewer save a refreshed sign-in under the same lock as other Codex processes. Without `auth.json`,
the reviewer keeps the original home so it can use sign-in tied to that path, such as an OS keyring.
In that case, a global `AGENTS.md` can still affect the review. If it does, suggest file-based sign-in
or another reviewer.
The report is created outside the checkout.
`--disable apps` removes connected ChatGPT apps, `--disable view_image` removes the native image viewer,
and `-c 'web_search="disabled"'` turns off built-in web search. These flags target named tools.
New or renamed tools can require fresh verification and changes to the flags after a Codex upgrade.
`--json` reports the thread ID. For an isolated reviewer, the helper copies the saved session to a
temporary file before removing the home. Otherwise `usage` points to the saved session in the
original home. Run
run `shaka usage --host codex --file USAGE --commit "$(git rev-parse HEAD)" --contribution review --all-turns`
on it. A missing `usage` means the helper could not find or copy the session, and review usage stays UNKNOWN.
Isolated review sessions do not appear in the user's own Codex session history.
`codex exec review --base REF` cannot accept the custom review prompt, so the helper uses `exec`.

Claude Code, when the trusted entry names an effort and no model:

```bash
shaka review run --root . --base "$BASE" --head "$HEAD" --reviewer claude \
  --criteria-ref "$TRUSTED" --ledger "$LEDGER"
```

When it names none:

```bash
shaka review run --root . --base "$BASE" --head "$HEAD" --reviewer claude \
  --effort medium --criteria-ref "$TRUSTED" --ledger "$LEDGER"
```

A current-host Task or subagent that selects a Claude model is not this `claude` local
reviewer and cannot replace `claude -p`. It also is not evidence for `--unavailable`.
Apply the same failure-cause check before marking `claude` unavailable.

The helper runs `claude -p --permission-mode plan --permission-prompts none --restricted
--safe-mode --strict-mcp-config --effort EFFORT --output-format json -`. It rejects an error,
empty result, or wrong-head attestation. `-p` prints and exits; JSON holds the review text and
native token counters. Run `shaka usage --host claude-code --file PATH --commit "$(git rev-parse HEAD)"
--contribution review` on the corresponding Claude session. `--permission-mode plan` with
`--permission-prompts none` withholds edits
and denies anything that would prompt. `--restricted` removes command-running tools.
`--safe-mode` disables project CLAUDE.md, skills, plugins, hooks, and MCP while **keeping
Claude.ai OAuth**. `--strict-mcp-config` with no config drops MCP servers. Do **not** add
`--bare`: that flag skips keychain and OAuth (`Not logged in · Please run /login`) and only
accepts `ANTHROPIC_API_KEY`, so a logged-in Max/claude.ai session looks unavailable.
`--effort` is recorded in the attestation. Pass `--model NAME` to pin the reviewer model;
the helper adds `--model NAME` to that command and reports it as `requested_model` in every
result. That is the request, not proof of the model that ran; the usage JSON records the
routed model. Without it, the CLI's default model runs. Check `--help` before relying on these flags.

Grok 1.0.30:

The Grok reviewer needs a model. When the trusted entry names a model and effort, or Grok is a
fallback, pass the `shaka reviewer` value, which names it:

```bash
shaka review run --root . --base "$BASE" --head "$HEAD" --reviewer grok/grok-4.7 \
  --criteria-ref "$TRUSTED" --ledger "$LEDGER"
```

When it names neither, set `MODEL` to a model the installed Grok CLI accepts:

```bash
shaka review run --root . --base "$BASE" --head "$HEAD" --reviewer grok \
  --model "$MODEL" --effort high --criteria-ref "$TRUSTED" --ledger "$LEDGER"
```

The helper runs `grok --prompt-file PROMPT -m MODEL --reasoning-effort high --output-format plain
--permission-mode plan --disable-web-search --no-subagents`, removes `PROMPT` afterward, and
checks the report attestation. `--permission-mode plan` withholds edit approval; the other two
remove web access and subagents.
If this review is a fresh Cursor chat, report it with
`shaka usage --host cursor --commit "$(git rev-parse HEAD)" --contribution review` from that chat, or that
command plus `--file` of its stop-hook jsonl. Pass its report to
`shaka review check --head "$HEAD" --reviewer grok --report PATH`; the result is `reported`,
not a claim that the Grok CLI launched. Parent-agent Cursor records exclude subagents.

Gemini (Antigravity CLI 1.5.20), when the trusted entry names no model; otherwise pass the `shaka reviewer`
value, which names it:

```bash
shaka review run --root . --base "$BASE" --head "$HEAD" --reviewer agy \
  --criteria-ref "$TRUSTED" --ledger "$LEDGER"
```

The helper runs `agy --input-format text --output-format json --sandbox --disable-slash-commands --settings JSON` from its neutral directory (`local_review/gemini.rb` sets `toolPermission: request-review`, denies command, write, MCP, and URL actions, and points lookup at the commit export; `agy` 1.5.20 still permits `read_file` on other host-readable paths) and saves a scoped usage artifact for [Antigravity usage](usage-reporting.md#what-the-antigravity-reader-includes).

OpenCode (2.1.0) always takes the `shaka reviewer` value, such as `opencode/anthropic/claude-opus-5-5`.
The helper runs `opencode run --standalone --format json --model MODEL[#EFFORT]` from its neutral directory
(`local_review/opencode.rb` sets an empty `XDG_CONFIG_HOME`, clears inherited config overrides, disables
project config, and denies every tool except read, grep, glob, and list inside the commit export; a system-wide
OpenCode config [can widen that](https://github.com/shakacode/shaka/blob/main/docs/settings.md#model-and-effort-values),
and integrations saved in OpenCode may still start MCP servers). Its usage
stays UNKNOWN; the result's `usage` names the OpenCode session as `session:ID`.

Local reviews exercised the Codex flags. Codex session logs confirmed the model
and effort flags. The Claude and Grok flags come from each CLI's `--help`.
The helper's neutral directory prevents
the reviewer host from loading candidate `AGENTS.md` and similar instructions; the candidate
diff remains untrusted review data. Restrict execution for untrusted contributions under
[what the helpers protect](delivery.md#what-the-helpers-protect). Codex's
`--ignore-user-config` drops config-defined MCP servers, Grok manages them through
`grok mcp`, and Claude's `--strict-mcp-config` without a config file loads none. A Codex
review records the effort passed with `--effort`, or UNKNOWN when none was named. Check `--help`
before relying on any of these; flags move.

A local review is **UNVERIFIED** until the owner publishes its report, including that closing
line, to the pull request. The owner verifies each finding against the code, makes the edits and
tests, then publishes the review after pushing.

## Host approval and denial

If the host denies `shaka review run` before launch, follow
[host-denied review recovery](host-denied-review.md). Reuse the
[review consent](review-consent.md) resolved during planning; resolve changed scope before launch. Read the
recovery procedure only after a denial; it covers permitted retries, honest not-run
evidence, and a synthetic replay.

## Run the review loop with a ledger

Keep every round in one ledger, a JSON file outside the checkout. Give each task its own
directory under `~/.local/state/shaka/reviews/`, created when the loop starts:

```bash
LEDGER_DIR="$HOME/.local/state/shaka/reviews/OWNER-REPO-ISSUE-$(date +%s)"
mkdir -p -m 700 "$LEDGER_DIR"
LEDGER="$LEDGER_DIR/ledger.json"
GOAL="$LEDGER_DIR/goal.md"
```

Write the plan recommendation's `value` and `scope` lines to `$GOAL` and pass
`--description-file "$GOAL"` to every round. This file tells the reviewer what the change is for; update it when the plan changes.
When intake gave a readback, include it with human corrections, screened for private
content, so reviewers assess the same assignment the PR's **Goal** and **Done when** describe.

Do not reuse another task's directory, and do not put the ledger in a temporary directory:
`review run` adds `ledger_warning` to its result when it sits in one. Pass `--ledger "$LEDGER"`
to each `shaka review run`: a completed round adds its head, reviewer, effort, requested model,
report, prompt source, criteria commit, and usage path. The round and the run result name the
helper's copy of the report in `reports/` beside the ledger; read that copy, and move the
directory as a whole. When `review publish` stops and names a round whose report is unavailable,
do not recreate the report from memory. The table's Model column shows attribution from
native usage: the top-level CLI model, one canonical aggregate model, or a `shared:` list when
aggregate usage reports several models. The list records model usage without assigning a primary
model or claiming which model wrote the review. If an aggregate entry lacks a canonical name, the
round shows the top-level model with `other models unknown`, when present; otherwise it leaves
Model unknown so a later complete usage record can supply it. The separate `shaka usage` report
leaves Routed model unknown whenever aggregate tokens span multiple entries, because they cannot
be assigned to one model's rate. The ledger stays private until you publish it.

Use the class definitions in the fixed rules printed by `shaka review-prompt`.
Repository editorial prompts do not replace those definitions.

Fix regressions even in unchanged callers. For a valid defect or risk outside
the goal, including behavior the change neither alters nor worsens, record
`decision_needed` with a follow-up option. If the maintainer widens scope, update
the goal and fix it. If they choose the follow-up or accept the consequence,
record `accepted` with their decision.

Handle in-scope findings by class.

| Class | In the loop |
| --- | --- |
| `defect` | Reproduce it where practical, fix it in the round's one repair commit, review again |
| `risk` | Fix it when the fix is clearly correct. Otherwise assess the evidence and use the dispositions below |
| `nit` | Document it for a later decision; never fixed in the loop |

Record all findings together.

```bash
shaka review record --ledger "$LEDGER" --content-file FINDINGS.json
```

```json
{
  "findings": [
    { "id": "F1", "summary": "Exit code is 0 on a failed push", "class": "defect",
      "disposition": "fixed", "commit": "FULL_FIX_SHA" },
    { "id": "F2", "summary": "Rename run_all", "class": "nit", "disposition": "documented",
      "note": "Outside this change" }
  ],
  "model": "gpt-6-sol", "tokens": "41,200"
}
```

Finding notes are published in the comment. Keep every `note` public-safe.

Use these dispositions:

| Disposition | Use when | Published status |
| --- | --- | --- |
| `open` | The agent still has a fix or assessment to complete | Open |
| `decision_needed` | A consequential design choice needs the maintainer | Needs your decision |
| `fixed` | A fix commit exists; publication waits for its review | Fixed, in history |
| `dismissed` | Evidence disproves a defect or shows a risk needs no action. Explain in `note` | Dismissed, in history |
| `accepted` | The maintainer explicitly accepts the consequence | Accepted, in history |
| `documented` | Earlier records or optional nits | Unassessed for defects/risks; nits in history |

For `decision_needed`, give the options, tradeoffs, and recommendation in `note`.
Copy the question into the PR description's `decisions` and wait before dependent work.
Use `accepted` after the maintainer chooses, with a public-safe `decision` recording
who chose what and a `note` explaining the consequence. Ruby requires those fields;
the agent verifies the human decision. Explicitly fixed, dismissed, and accepted findings are
resolved for the loop cap. A clean later review does not close an older finding.

To update an earlier batch after a fix or decision, run `review record` with
`--head REVIEWED_SHA` and that batch's complete findings and reviewer mappings.
Republish the ledger to refresh the current summary and collapse older reports.
Keep the same IDs, reporting reviewers, and original reports; recording a disposition
is not a new reviewer finding. For an earlier batch, a fixed disposition names a later
reviewed commit containing the fix; unreviewed revisions are refused. Existing fix references
already checked when the loop advanced remain valid. Omit `--head`
to record the newest batch before the next review.

`fixed` needs the fix commit's full SHA. The helper refuses a
fixed nit, a count that differs from the report's `FINDINGS n`, and a repeated id. Give a
finding the same `id` when a later round raises it again: the comment then flags a finding that
returned after its fix, a sign the fixes are not converging. Give a new finding an id no
earlier round used: the outcome follows each id's latest disposition, so reusing one for a
different problem can hide an unfixed defect. `model`, `tokens`, `cost`, and
`estimate` are optional, as described below, and a top-level `fallback` sets the fallback notice.

`review run` refuses a new head until every round on the last head has its findings recorded
and none of them is still `open` or a `documented` defect.
Another reviewer may join the last reviewed head. It refuses any other head the ledger already
reviewed, a head that lacks the last reviewed head or any recorded fix commit, a fix recorded as the
head it was found in, and a different `--base`; after a rebase, start a new ledger. Publishing
refuses a fix recorded by any round on the last head, because no later round has reviewed it.

When `evidence verify` reports review evidence superseded because settings components differ,
such as after an update changed the installed code that runs or checks evidence, review the same head again with the same
ledger; do not invent a commit or start a new ledger. Record the earlier batch and settle its
open findings first, then run every reviewer again with `--settings-ref` and record the new
batch as usual. The ledger refuses this when no material setting changed or an earlier round
on the head ran without `--settings-ref`.
The next round's prompt
lists, as review data, every earlier finding's id, class, summary, and latest disposition
(including fixed, open, decision-needed, and closed dispositions), plus the commits since the newest
reviewed head before this one. It asks the reviewer to confirm each fix and to review the full diff fresh.
It leaves out each `note`, so the reviewer does not anchor on the author's reasons.

When several reviewers read each head, as `shaka reviewer` lists them, start them all against
one ledger before recording anything; they can run at the same time. Their rounds on one head
form a batch. While a review runs, the ledger marks it running, and `review record` refuses the
batch until every running review has finished. Record the whole batch in one triage: list each
problem once, and map every reviewer that reported it to that reviewer's own number for it in
`reviewers`, so a problem both found gets one entry and one fix. Put each reviewer's usage under
`usage`, keyed by reviewer. Here Codex's finding 1 and Claude's finding 2 are the same problem:

```json
{
  "findings": [
    { "id": "F1", "summary": "Exit code is 0 on a failed push", "class": "defect",
      "disposition": "fixed", "commit": "FULL_FIX_SHA",
      "reviewers": { "codex": "1", "claude/claude-sonnet-5-5": "2" } }
  ],
  "usage": { "codex": { "model": "gpt-6-sol", "tokens": "41,200" } }
}
```

The helper refuses a finding without `reviewers` when the batch has several rounds, one
reviewer's number claimed by two findings, and a count that differs from any reviewer's
`FINDINGS n`. It does not read the numbers inside a report, so match each number to the
report yourself; the checks make each reviewer's findings map one to one by count.
The published comment keeps retained unresolved findings visible and puts settled findings
inside its history. Under each report of a commit several reviewers read, it shows which
of that reviewer's findings became which finding. A solo report has no collation mapping.
Once a batch is recorded, no reviewer can join it. A round whose start checks read a ledger that changed while it ran, other than by
another reviewer of its commit, is refused; run it again.

### Decide whether to continue

Compare review history, repair diffs and test results. Continue with a specific
behavior to verify. Stop once validation and review cover the current head and
no substantive finding or decision remains. When a repair addresses an earlier
batch, validate and review the fix before updating that batch to `fixed`.

Apply the workflow's [checkpoint rule](post-implementation-validation.md) to
stalled repairs, including related failures under new IDs. Simplify without
losing the goal, review coverage or final checkpoint. Record deferred work and
the next step on the existing issue or PR. File separately only for independently
actionable work with filing authority.

Decide routine changes yourself. Ask only about consequential tradeoffs and
recommend a choice.

### Check limits before launching reviewers

Shaka sets no default round or spending limit. Check user, repository and external
limits before starting a batch. If required coverage cannot fit, pause, keep the
ledger and report the restriction and next check. Exhaustion alone calls for no
question or request for more rounds.

`review.local_max_rounds` counts distinct commits per ledger. To remove a recorded
cap, use `--settings-ref` with the updated settings and `--repository OWNER/REPO`.
Omitting the key with `--criteria-ref` alone retains the cap.

For an explicit maintainer extension, pass `--max-review-executions TOTAL --budget-reason TEXT`
to `review run --ledger PATH`. Record a public-safe reason describing that authorization.
TOTAL is an absolute task limit, including all existing ledger reviews; overlapping prompts
do not add budgets. The selected limit replaces the repository round cap for this ledger.
Each permitted review start consumes a slot even if its launch or report fails. The ledger
retains the limit, consumed starts, reason and prior reviews; subsequent runs reuse it without
flags. Several reviewers of one commit each consume a slot. Verify human authorization
before selecting the total.

At either limit, `review run` refuses the excess start with `failure_stage: round_cap`.
An authorized push with unresolved defects shows **Loop bound reached** and a
reassessment prompt. Publication still refuses an unreviewed fix.

### Publish the ledger

In Explain, push and open or adopt the pull request. When carrying validation forward, confirm
the live PR points to the pushed head. Then publish:

```bash
shaka review publish OWNER/REPO NUMBER --content-file "$LEDGER"
```

## Publish content

The ledger is the content file. Without one, the content JSON lists `rounds`.
Copy each round's `head`, `reviewer`, and `report` from its `review run` or
`review check` result and add its `findings`. Copy `selection_hint`, `prompt_source`,
`criteria_ref` and `coverage` when supplied. Include
`review_policy` and `commands` when the result supplies them so the comment
can report configured shortfalls and sandbox failures. Publishing checks that
the findings match the report's `FINDINGS n`.
It also refuses one reviewer reading a commit twice, rounds of one commit listed apart, and a
fix recorded in the commit its round reviewed. A
content file without a ledger gets only these checks: publishing does not read Git history, so
use `--ledger` when fixes must be proven to follow and reach the reviewed head.
`review run` captures a redacted `usage_record` from supported native sources and keeps it
with the ledger round. Supply the saved review results through description's `--review-result`
inputs to include every ledger round in the canonical PR usage table automatically, even after
temporary source cleanup. Retain saved results for description publication; keep the ledger
for findings and reports.
Earlier rounds without captured records still accept `model`, `tokens`, `cost`, and
`estimate`; subscription estimates belong in `estimate`, never `cost`.
When `shaka reviewer` did not return `different_provider`, add
`fallback` with its `outcome` and one `attempts` entry per reviewer tried, copying each
`reviewer`, `failure_stage`, and `reason` from its `shaka review run` result. Leave
`attempts` empty when selection tried no other reviewer. Copy the last `shaka reviewer`
result's `provider_coverage` object to the top level unchanged. The helper replaces each `reason`
from its first absolute or home-directory path onward with `[path]`, so a setup failure does
not publish a local file location.

```json
{
  "rounds": [
    { "head": "SHA", "reviewer": { "cli": "codex", "provider": "openai" }, "report": "/tmp/shaka-review-x.md",
      "prompt_source": "Shaka default", "criteria_ref": "TRUSTED_SHA",
      "model": "gpt-5.5", "tokens": "41,200", "estimate": "$0.17",
      "findings": [
        { "id": "F1", "summary": "Rename run_all", "class": "nit", "disposition": "documented" }
      ] }
  ],
  "fallback": { "outcome": "same_provider", "attempts": [
    { "reviewer": { "cli": "grok", "provider": "xai" }, "failure_stage": "executable_missing", "reason": "grok is not on PATH" }
  ] }
}
```

The helper checks that each report closes with the attestation for its round. Reports are
published verbatim, so before posting it asks GitHub to render the comment and refuses when an
unclosed code fence or a stray disclosure tag in a report would hide the attestation. Where GitHub
refuses that preview, it checks each comment once stored and restores or deletes one it changed that fails;
an unchanged comment and a failed undo are named as still published. The
check cannot stop two reports that together imitate a round's layout, for example a reviewer
steered by the PR it reads. The attestation and the summary table stay authoritative, because
the helper writes both itself. It posts one `Local Adversarial Review` comment for the whole
loop. The comment opens with the newest reviewed revision, its outcome, a compact table of
findings needing attention, and coverage limits, each shown once. A table of reviewed commits
gives every reviewer's finding count and what became of those findings. Each finding lists
every reviewer that reported its ID. Explicitly fixed, dismissed, and accepted findings move
into evidence history; earlier documented defects and risks remain visibly unassessed.

One closed disclosure holds finding details, disposition explanations, decision records,
one line for each triage change, and execution metadata. Each reviewed commit then has its own closed
disclosure with its subject, coverage summary, and original reports. Missing coverage
stays UNKNOWN; full coverage notes remain in each original report.
The newest round's attestation closes the comment, where `merge` reads it.
A commit GitHub does not have, such as one a rebase replaced before it was pushed, links to the pull
request commit with the same subject, author date, and change; without one, it is named without a link or subject.

Republishing the same ledger edits its comment in place. A fresh ledger gets its own comment
and can link to the preceding attested report published by the same account on the PR.
After a rebase or base change starts a
fresh ledger, carry the earlier ledger's still-applicable findings into the new one, publish
it, then fold the earlier ledger's comment with
`shaka review collapse OWNER/REPO NUMBER --current NEW_ID --superseded OLD_ID`. When reports would pass GitHub's
65,536-character limit, the oldest commits' reports move into `earlier commits` continuation
comments. If the main comment still does not fit, history lines shorten, then are counted,
earliest change first. One commit whose reports cannot fit any comment is refused: shorten its reports and
publish again. All comments are rendered and checked before any is posted, except where GitHub
refuses that preview: then each is checked once stored, and earlier ones can stay posted when a
later one fails. After a partial failure, retry the same content file to update posted entries and
finish the rest.

The result's `comments` lists the published entries, and `summary` gives totals across the loop
and its outcome. Copy that summary into the PR description's review history details; native
usage records still belong in `usage.records`.

After every successful publication, `review publish` collapses older owned Shaka
review comments from the ledger: its continuation comments and any comment the earlier
per-commit publisher posted for an earlier commit holding only the ledger's reports.
Other reports, including earlier reports at the same revision, stay visible for explicit assessment.
Cleanup also skips when the current PR head has no report in that publication.
Its `cleanup` result lists confirmed edits, unavailable cleanup,
or a skip when no visible owned current-head report exists. A cleanup failure
returns nonzero while retaining the published comments; inspect the gap and retry.
For independent cleanup, use:

```sh
shaka review collapse OWNER/REPO NUMBER
```

The command links earlier Shaka local review comments from the publishing account
to its newest visible report for the current PR head. Findings and reports remain
expandable, and closing attestations stay readable by `merge`. Active reports for the same
commit stay visible; already archived reports link to the current one. Collapsing history does not resolve findings or native threads;
comments by other accounts stay intact. Before publication or standalone cleanup, carry still-applicable material findings
into the current review summary.

The standalone command also lists confirmed edits and unavailable cleanup. A failed
edit returns a nonzero exit; inspect the failure before retrying.
Without a visible owned current-head report, cleanup skips without failing. If the
PR returns to a previously archived head, republish its report before cleanup.
Earlier, per-commit, and loop Shaka review keys are all recognized. Cleanup can run
independently after publishing.

After assessing completed CI feedback, also minimize obsolete bot review reports
and notices with GitHub's native **outdated** disclosure. Read them with `shaka comments`
at the current head first. Select reports that earlier commits have superseded and
notices that no longer help the reader. At any point, you may also minimize a bot
comment that contains no review findings, such as a skipped-review, plan, upgrade,
or status-only notice. For a CodeRabbit review-limit notice, record `rate-limited; no
review completed` in the existing review summary even when it concerns the current head. Carry
still-applicable findings into the current summary; leave current review reports
and discussions with unaddressed material concerns visible. A different SHA alone
does not establish that findings are resolved. The agent makes this assessment;
Ruby does not parse each bot's report format or decide which comments are obsolete.

```sh
shaka review collapse OWNER/REPO NUMBER --head FULL_CURRENT_SHA \
  --bot-comment ISSUE_COMMENT_ID --bot-comment ANOTHER_ISSUE_COMMENT_ID
```

This selection mode minimizes only the specified bot issue comments admitted by
the trusted comment reader. It needs no local Shaka report or per-commit publisher.
Ruby checks bot identity, comment identity and content, an open PR at the expected
head, permission to minimize, and GitHub's stored minimization state. It preserves
the body and any existing minimization reason; human comments, native review
summaries and inline threads are outside this mode. The result lists confirmed
changes, already minimized comments and failures; failures return nonzero. A head
change after a confirmed mutation appears as both a confirmed change and a failure,
so the result retains the actual edit and reports the changed context. Head
and body checks cannot make GitHub's minimization mutation atomic with concurrent
changes. Inspect reported failures before retrying; no automatic rollback occurs.

Evidence comments posted directly with `gh pr comment`, such as captures and samples,
carry no Shaka key, so no publisher folds them. After posting the replacement, pass its
ID as `--current` and each comment it supersedes as `--superseded`. Select earlier folded
comments again so they link the newest one.

Each selected comment keeps its writer identifier line, then links the current comment
above its original body in expandable details. Ruby checks that every comment is on this
pull request, was written by the authenticated account, starts with the `🤖` writer
identifier, and that each selected one is older than the current one. It also checks
GitHub's rendering and the stored body. It does not judge whether the evidence is
obsolete. Failures are listed and return nonzero.

When `--current` is a Shaka local review comment, each selected comment must be one too. The
current one must be visible and review the pull request head. Each selected one is folded as
publication folds it, with its closing attestation left below for `merge`, and must review a
different commit; its age is not checked. One that already links the current comment counts as
folded. Any other selected comment left unfolded is listed and returns nonzero.

Record available native
model, effort, and usage with `shaka usage --commit "$(git rev-parse HEAD)" --contribution review` on the
reviewer's source; missing evidence is UNKNOWN. Add `--format json` to each `shaka usage`
command in this guide and put its `record` in the description's `usage.records`. Do not publish raw sessions or private
context. A recovery
note's Chat link follows its [publication
rule](delivery.md#recover-an-unfinished-pr).

Automated review comments are advice, not merge permission. Required GitHub
approvals and checks remain gates. The merge helper checks native readiness and
the current commit; it does not read or judge review findings for the agent.
No extra approval, review receipt, or review service is introduced.

For example, a repo that already runs Claude on PRs can pin the report author in
its trusted `AGENTS.md` seam:

```markdown
Review: use our existing Claude Code Review GitHub workflow. Read its comments
and inline threads from the pinned `claude[bot]` report author, address demonstrated
defects, and recheck fixes before merge.
```

The packaged [Claude review workflow](../config/claude-code-review.yml) is an example:
it inspects Claude's execution result, because an unsuccessful review can otherwise report a
successful action, and runs a short pass when the PR author published a local review of the head.

When later evidence challenges a recommendation, including after merge, follow
[record later review evidence](review-assessments.md). Assessments preserve the
original triage and add no merge gate.
