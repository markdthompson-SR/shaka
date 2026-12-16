# Model, token, and cost reporting

Report available usage for each task's commits and contributions:

```text
shaka usage --commit FULL_COMMIT_SHA --contribution implementation --format json
```

`--format json` prints `note`, `columns`, and `record`. Markdown stays the default.
Put each report's `record`, which includes its `columns` and its `note`, into the description
`usage.records` list, and one report's `note` into `usage.note`. The table is built
from those records, so everything it shows can be carried by a later publish. A
`details` item whose summary names usage is refused.

The description renders one table with a row per report label. Reports with the
same host, label, provider, configured and routed model, and effort, such as eight
review runs of one model, share a row marked `×8`; rows that share only a label also
show their host, model, and effort. With more than one row, a total row adds the USD
and credit estimates; it leaves token counts blank, because hosts count input
differently. The model line at the top of the description shows the USD total, so the
collapsed summary does not repeat it. Columns are USD, Codex
credits, Input, Cached input, Output, Reasoning, and Cache writes; a column no report
measured is left out. The table links to the reader-facing [usage and cost guide](https://shaka.shakacode.com/docs/reference/usage-and-cost)
for column definitions and accounting rules. Report names keep their hyphens from breaking the line. Dollar amounts are
rounded to cents, and token counts are shortened to about three figures, such as
45.3M; the hidden record keeps the exact counts. A
cell no report measured shows `—`, and `+` marks a minimum: a partial estimate, or a
sum that left out an unmeasured report. The total can count a response twice when two
kept reports partly overlap.

Reports from before this table are listed below it and left out of the total, which
then shows `+`. Each record is also kept as a hidden block holding its reported
columns and note. A later publish that carries the block puts its row back in
the table.

Keep usage archive comments, including superseded sets as history. If an archive
cannot be verified, restore its original bytes; do not remove references or substitute
zero. Update Shaka before refreshing an archived PR, and keep a compatible helper
when reverting.
If original records are unavailable, stop and report the missing accounting for a
maintainer decision; never claim complete history after removing its references.

Each report is priced once, when `shaka usage` runs, with the rate card installed then.
A carried report keeps that price; nothing reprices it. A collapsed **How each report
was measured and priced** list under the table shows each report's rate card,
the date its prices were verified, source links, and what its sources left out. Known accounting
boilerplate moves to the guide; unknown prose and report-specific limitations stay visible.
The full original note stays in the hidden record for later publication. A PR left open across
a price change therefore shows which rows used which prices. To price every row with the current rate card, rerun `shaka usage` for each report and
publish the new records. A dated price still follows each response's date.

Put that `usage` object in the PR, or the JSON report in the final response when
there is no PR. **Native** figures come from the host's records. **Estimated** figures apply a
rate card to those records. `UNKNOWN` means the records do not establish a value;
it never means zero.

## Save usage on the PR

Append native response records to the PR when work may change hands. A later owner
recovers them from GitHub without the earlier machine's transcripts.

```text
shaka usage publish OWNER/REPO NUMBER --commit SHA --contribution implementation --event commit --all-turns
shaka usage collect OWNER/REPO NUMBER
```

`publish` takes the source options of `usage`; keep the task's `--since-time` or `--turn`
selection on every publication. After a failed write, rerun it; already-saved responses are
not duplicated. Collection ignores comments from accounts without write access, so `publish`
fails for one. A comment `collect` names as unreadable stops every read until its owner
repairs or deletes it.

`publish` skips complete empty snapshots that measured no responses (retaining incomplete
unreadable gaps), packs per-response records into compact compressed v2 comments (splitting
when a chunk exceeds the 60,000-character comment budget or the 4 MiB uncompressed payload
limit), and minimizes each newly posted comment as resolved. If minimization fails, the
snapshot stays saved and `publish` reports `minimized: false` without retrying minimization
on later runs. `collect` reads both v1 and minimized v2 comments; older Shaka installs ignore
v2 comments until updated.

`handoff` owes a snapshot with a measured response for the current head. When no measured
response can be published, as for a host without a reader or an aggregate-only source, pass
it `--usage-gap REASON`.

Only the task owner puts `collect` output in the description `usage` object. Other contributors
publish and leave the description alone. On a conflict, inspect the comments for
the response that `collect` names. Leave the disputed total unpublished until
the conflict is resolved. Keep a legacy report until its source is published.

## Select the work being reported

The helper supports Codex, Claude Code, Cursor, OpenCode, Pi, and Antigravity. It
normally selects the latest turn. That is a snapshot, not necessarily the whole task.

| Option | Use |
| --- | --- |
| `--host NAME` | Select a host when multiple host markers are present |
| `--file PATH` | Read a saved native source; repeat for additional sources, except Antigravity, which takes one |
| `--turn ID` | Select specific turns; repeat as needed. Each host section below names the ID field |
| `--all-turns` | Include a session dedicated entirely to this task; cannot combine with `--turn` |
| `--since-time UTC` | Include responses at or after the task began in a shared session; whole-second sources include the start second. Cannot combine with `--turn` or `--all-turns` |
| `--commit SHA,SHA` | Associate the selected interval with several commits |
| `--contribution CATEGORY` | `implementation`, `review`, `integration`, or `shared-planning` |

Record the UTC start time before the new task begins. Use explicit `--turn` IDs
when that time is unavailable or the boundary must be exact, and mark an uncertain
interval SHARED.
The start time and native response timestamps may use `Z` or a numeric timezone offset; the report presents their interval in UTC.
The command fails if a response has no usable timestamp with a timezone, or if any native source is incomplete. A failed export, unreadable record, or missing response identity could undercount the selected interval.
It also fails when the start time selects no responses or any selected source record is aggregate usage.
For sources recording only whole seconds, it includes the full cutoff second so responses from the new task are not lost. That boundary can include an earlier response from the same second; treat its attribution as shared.

A `--turn` ID that matches no readable response fails with the expected field
instead of printing an empty table. A source with no readable responses still
reports them as unavailable.

Use explicit host selection for a child agent launched inside Pi, which inherits
Pi's process marker. Selecting Pi never falls back to unrelated Codex records.

Report local review from the **reviewer's** source with `--contribution review`.
Include available retry and contributor records. Reports say hosted reviewer and
tool-model usage is not counted; it is absent, not zero.

An interval associated with several commits is **SHARED**. Never divide its tokens
into invented per-commit amounts. Preserve the original mapping after squash and
associate the merged SHA without recounting it.

Where a reader accepts several files, the helper deduplicates response IDs across
them, including resumed or forked copies, and ignores cumulative snapshots. Conflicting counters,
configuration, or interval metadata produce `UNKNOWN`.

## Keep earlier reports when work changes hands

Pass each JSON `record` through in `usage.records`. When `description` republishes
a PR, it keeps earlier reports unless a newer record covers the same work, so a
handoff between hosts or models keeps every contribution. The kept text is the
earlier marked report: a record's row rejoins the table, and a report from before
the table existed stays below it. A report that read no source gives way to a
complete report from the same host that measured the same contribution and commits.
Fork PRs never carry reports.
The command prints how many reports it retained, replaced, and dropped. A newer
report that kept only some counters can still replace an earlier report.

## Reading the result

The Markdown report records commits, contribution, observed interval, source
version, provider/model/effort, and token categories. Its metric rows have one column
per configuration. Configured and routed models remain distinct.

| Host | Input and cache categories | Other limits |
| --- | --- | --- |
| Codex | Input includes cache reads; cached input must not be added again. Cache writes have their own field. | Reasoning is part of output. Routed model is unknown. |
| Claude Code | Input excludes cache reads and writes; all three are separate amounts. | Reasoning is part of output. Configured model and native total are unknown. |
| Cursor | Input includes cache reads and writes; rows show the subsets. | Reasoning, native total, and parent-chat subagent usage are unknown or absent. |
| OpenCode | Input excludes cache reads and writes. | Native total sums input, output, reasoning, cache reads, and cache writes; OpenCode 2 omits it, so it is unknown. |
| Pi | Input excludes cache reads and writes. | Native total is copied. Reasoning, when recorded, is part of output. |
| Antigravity | Input excludes cache reads. Cache writes are unknown. | Reasoning is part of output. Routed model and native total are unknown or absent. |

Reports are **PARTIAL** while sources omit active work, reviewers, subagents, or
tool-model usage. They do not establish actual charges or human active time.
Missing usage does not block an otherwise authorized PR or merge.

## What the Codex reader includes

The reader finds one matching session under `CODEX_HOME` (default `~/.codex`)
using the exposed thread ID, then verifies session metadata. It does not search
unrelated transcripts or use a parent's session. Inherited host context means the
source may be shared; it does not prove which agent produced every response.

Each supplied file contributes its latest turn by default. The reader reports
configured provider/model/effort, token categories, cache writes, and native total.
The tested records do not establish the routed model.

Validation used desktop `0.154.0-alpha.6.2` and CLI `0.154.0` records. A fresh CLI
trial matched 14 responses to an independent aggregate; supplying the source twice
did not change the result.

## What the Claude Code reader includes

`CLAUDE_CODE_SESSION_ID` selects a transcript under `CLAUDE_CONFIG_DIR` (default
`~/.claude`). The reader checks its ID and includes subagent transcripts from the
selected turn. A turn is the `promptId` on a `type: "user"` record, not that
record's `uuid`. List them in order with
`jq -r 'select(.type == "user") | .promptId' FILE | uniq`. Multiple supplied files use
the first file's latest turn by default. Streamed copies count once, using the final
usage line.

For CLI reviews, save `claude -p --output-format json` output. The reader consumes
the result object's `usage`, never its review text, and its turn is the `session_id`. An `is_error` result is unknown.
A present top-level `model` is used; otherwise a single `modelUsage` entry can supply
`canonicalModel`. Multiple model entries leave the route unknown. Effort is reported
only when recorded. Shaka marks its fresh, non-resuming CLI launches as independent
calls. For those saved results, a present `total_cost_usd` supplies the host's cost
estimate even when the model or billing speed needed by the rate card is missing.
Unmarked results use the rate card: a native total might include resumed-session
spend. These are [client estimates](https://code.claude.com/docs/en/agent-sdk/cost-tracking),
not invoices; native result cost can include subagents while its tokens cover the main loop.

Transcript responses report the routed model and recorded effort. Validation used
desktop `2.1.270` and CLI `2.1.272`: an independent aggregate matched a session with
a subagent, and two CLI runs matched the host's totals. The transcript format is
internal and version-dependent; unreadable records produce `UNKNOWN`.

## What the Cursor reader includes

`CURSOR_CONVERSATION_ID` selects one JSONL file under `CURSOR_USAGE_DIR` (default
`~/.cursor/shaka-usage`). Install the [stop hook](installation.md#cursor) to
persist allowlisted usage fields. Transcripts and bubble `tokenCount` values are
unused because tested Grok sessions stored zero there despite hook-reported usage.

A turn is a `generation_id`; the default is each file's latest generation.
`stop` and `afterAgentResponse` events for one generation count as one response.
The installed hook saves `stop` events. Parent events exclude subagents; a local
review in another conversation needs its own report.

Validation used desktop `3.20.21` / `grok-4.6` and `3.21.16` / `grok-4.7` payloads.
The reader accepts `reasoning_effort` when `effort` is absent. The `context`
parameter is not a price.

Without records, the report says `usage reader unavailable: no readable Cursor
stop-hook records`. Host context may still supply provider `cursor` and model or
effort from `CURSOR_MODEL_ID`, `CURSOR_MODEL`, and `CURSOR_MODEL_EFFORT`. Explicit
file or turn selection does not borrow the current chat's model environment.

Doctor fails when the stop hook is absent from `~/.cursor/hooks.json`. A missing
file for the current conversation only degrades, as expected before its first stop.

`shaka usage` in that conversation remembers the selection, and `shaka description`
remembers the pull request when the report is Cursor. After the stop hook writes
the record, it fills that published row once, including effort from the hook payload.
A later session does not have to republish it. A non-Cursor row added or edited
after publication stays, and a remembered selection for other work is not added.
The conversation stores the last description it published, and a filled selection
is not replayed for a later one. The first stop after a selection is remembered
stamps that generation, so a retry or a later description still counts it when
the selection asked for the latest one. The update
runs only for a request this conversation stored, and a failed update leaves the
description unchanged.

## What the OpenCode reader includes

Name a session with `--host opencode --session ses_ID`; find it with
`opencode session list`. The reader also accepts `OPENCODE_SESSION_ID`, which
OpenCode 2 sets in the tool environment, or saved exports through repeated `--file` options.

The reader runs `opencode export`, or `opencode api get /api/experimental/session/ID/export`
when `opencode --version` reports 2 or later, because OpenCode 2 removed `export`. It keeps
per-message metadata, never message parts or content containing transcript text.
Both commands truncate piped JSON, so output is redirected to a temporary file before parsing.

A turn is a user message. Assistant messages join it through `parentID`; an
OpenCode 2 export has none, so each joins the nearest earlier user message. An
OpenCode 2 compaction that reports tokens counts as a response; a response that
ended in error without tokens does not. The
default selects the latest user turn; `--all-turns` includes responses with
identified turns. Rows use the export's provider, session model as configured
model, response model as routed model, and response variant as effort. OpenCode 2
exports report no version, so the source version is unknown.

A 49-response session from 1.18.31 matched an independent aggregate for response
count, all five token categories, total, interval, and version. Missing configured
models and unreadable records stay unknown.

## What the Pi reader includes

`PI_SESSION_FILE` must point to a v3 session whose nonempty header ID matches
`PI_SESSION_ID`. Missing, ephemeral, older, malformed, or mismatched evidence
produces `UNKNOWN`. Saved evidence can use `--host pi --file PATH`; earlier sessions
need reopening or export with current Pi.

The reader validates entry IDs and parent links, then walks from the active leaf
to the root. Abandoned branches are excluded. A turn is a user message and the
following assistant responses before the next user message. Multiple files default
to the first file's latest active-branch turn. `--turn` selects active-branch user
entries; `--all-turns` includes all identified turns on that branch.

Rows use each response's selected provider/model, optional `responseModel` as the
route, and active-branch thinking-level entries as effort. Missing reasoning stays
unknown unless zero output proves zero reasoning. Invalid reasoning or reasoning
greater than output makes that response's usage contradictory.

Pi's `usage.cost.total` supplies **native nominal cost**; Shaka does not recalculate
it. Validation against Pi 0.85.1 matched independent active-branch aggregates for
tokens and cost. Malformed trees and conflicting copies produce `UNKNOWN`.

The reader excludes compaction, branch-summary, and tool-nested model usage and
discloses excluded summarizer usage on the active branch. A dedicated session's
`/session` total may be separate comparison evidence; do not edit it into the
helper report or attribute summary usage to a turn.

## What the Antigravity reader includes

`ANTIGRAVITY_CONVERSATION_ID` and `ANTIGRAVITY_APP_DATA_DIR`, set in the agent's shell,
select `brain/CONVERSATION_ID/.system_generated/logs/transcript.jsonl` under that data
directory. The reader keeps each step's index, time, model, and token counters, never
its content. A saved copy needs `--host antigravity --file PATH` with the path still
ending in `brain/CONVERSATION_ID/.system_generated/logs/NAME`, because that directory
identifies its responses. A transcript with an unreadable line reports no responses,
since the line could be a turn boundary. A local Gemini review artifact from
`shaka review run` carries `shaka_usage_scope: independent_call` and its `conversation_id`
(used as its `--turn` ID), so `--host antigravity --file PATH` accepts it from any path and includes its reasoning counter.

A turn is the `step_index` of a `USER_INPUT` step, and its responses are the
`PLANNER_RESPONSE` steps that follow. A step of another type counts when it carries a
token counter: compacting a conversation writes a `CHECKPOINT` step with counters and no
model. The reader takes one parent transcript per run and refuses a second `--file`,
because step numbers repeat across conversations. For selected turns, it follows `invoke_subagent` tool results (including nested subagents)
to read child transcripts at `brain/CONVERSATION_ID/.system_generated/logs/transcript.jsonl`
inside the same `brain` directory without retaining prose. Child responses count without a
`USER_INPUT` step; missing, empty, unreadable, cyclic, symlinked, or non-regular child transcripts
report a gap. `--since-time` fails when any turn has a gap.
Passing a standalone subagent transcript directly still has no `USER_INPUT` step and reports
no responses.

The recorded model is the ID the user selected, so it is the configured model. Its last
segment is the effort when it is `low`, `medium`, `high`, `xhigh`, or `max`; any other ending
leaves the effort unknown. A `gemini-` ID names Google as the provider; the transcript
names none for any other ID. A transcript from before Antigravity recorded models
keeps its tokens with an unknown model.

Validation used CLI `1.5.14` and `1.5.15`. Single-turn runs, a two-turn conversation, a
compacted one, and one whose transcript Antigravity had split into 100 KB chunk files
matched their `--output-format json` usage for input, cache reads, and output;
`transcript.jsonl` stayed whole after the split. Desktop app `2.34.0` and IDE `2.8.0` set
the same variables and write the same transcript under `~/.gemini/antigravity`. Their
sandbox hides files outside the workspace until the user allows the command.

## Cost estimates

For an OpenRouter usage source, read [recorded API charges](openrouter.md#recorded-charges)
only when collecting that source.

The helper prices supported responses individually before summing. This handles
model switches and context thresholds without charging cached input twice.
Effort has no price multiplier. Unsupported models, missing counters, and
contradictory records leave that response unpriced. The column then sums the
priced responses and marks the estimate `(partial)`, naming how many responses
were left out and why; it is `UNKNOWN` only when no response could be priced.

Implementation estimates read `skills/shaka/config/model-rates.yml` from the
git checkout of the current directory, including a command started in a
subdirectory of that checkout. Pass `--rate-root DIR` to name a different
checkout. Review estimates and every other contribution keep the installed card,
including when that option is set. The installed command still applies its own
pricing formulas. The report names the card it used. The verified date is the
date written in that card, so an implementation estimate can show a date supplied
by the candidate checkout. A card the installed loader cannot check fails the
report.

| Scenario | Treatment |
| --- | --- |
| Standard Codex credits | Configured supported OpenAI model. Codex has no separate cache-write charge. Shaka leaves responses with reported cache writes unpriced in this estimate. |
| Standard API-equivalent USD | Ordinary input excludes cache reads and writes. Cache reads use the published cache-read rate. Cache writes use the 30-minute rate. |
| Cursor on-demand USD | Configured supported Grok or Gemini model and recorded Fast or standard mode. Gemini has no separate Fast rate. Its Fast column repeats standard so the loader accepts the card, and an explicit Fast response stays unpriced. A missing flag uses that one rate. Grok's rates differ, so a missing or unrecognized flag stays unpriced. Cache writes remain ordinary input because no separate rate is published. |
| Anthropic list-price USD | Supported routed model first, otherwise supported configured model; standard speed and published fast-mode rates are priced. |
| Google list-price USD | Antigravity Gemini model, priced as the configured ID or that ID without its effort, such as `gemini-4-argon` for `gemini-4-argon-high`. |
| Pi native nominal USD | Copy the host's recorded cost instead of applying a rate card. |

Rate notes and source links apply only to supported provider/model pairs. A
supported model with missing counters still gets the rate note and an explanation
of its unknown estimate, except behind a Codex custom provider, whose list-rate note
appears only beside an amount it priced. The table's model is the one actually priced.

### Anthropic details

Input, cache reads, and writes are separate. Use the recorded 5-minute/1-hour
`cache_creation` split; an unsplit write total stays unknown. For models with
`fast: true` in the rate card, fast mode doubles all token rates, including cache
rates. Unsupported fast mode and unrecorded speed stay unknown. Standard and
fast responses remain separate columns.

Add the recorded web-search charge. An absent server-tool group or search counter
means no searches; a present malformed group or invalid count is unknown. Fetch
adds no separate charge. Server-side code execution is excluded because per-response
records do not establish container-time cost or monthly allowance treatment.

Recorded US-only inference applies 1.1 times token rates, excluding the per-request
search charge. Absent US routing uses the provider's global default. The September
23, 2026 rate record has no Anthropic long-context multiplier.

### Cursor and OpenCode details

The November 21, 2026 Cursor rate record covers Grok 4.6 and 4.7, including Fast
variants, and the selectable Gemini models at their published standard rates.
Grok 4.7 above 256k reported input uses twice standard rates, or three
times Fast rates. Grok 4.6 has no long-context multiplier. Gemini has no separate Fast rate. Its Fast
column repeats standard so the loader accepts the card, and an explicit Fast response
stays unpriced. A missing flag uses that one rate. A null or other unrecognized flag
stays unpriced. Grok's Fast rate is different, so a missing or unrecognized flag stays
unpriced.
Gemini 3.1 Pro's model page says input above 200k costs more, and the pricing table
publishes no second rate, so those tokens use the published base rate.
Cursor-only reports omit Codex credits.

OpenCode's cache-exclusive input does not match the OpenAI/Cursor estimator's
required input shape, so those scenarios remain unknown. Its Anthropic responses
also remain unpriced because exports lack billing speed, and its Google responses
because it counts reasoning beside output, while Google's rates price output that
includes thinking.

### Google details

Search grounding and explicit-cache storage are not recorded and are excluded. Claude
models run in Antigravity stay unpriced, and so does every Google model when the rate
card has no `google` section.

These are dated rate-card scenarios, not invoices. Subscription treatment,
discounts, service tier, routing, account terms, and actual charges may differ.

## Publish the report

Publish through the description `usage` object described at the top of this guide.
Keep the coverage note visible; do not replace unknown reviewer usage with zero.

Check task coverage before publishing. Sources can contain unrelated work even
when a launcher began with a single task. Select relevant turns rather than using
`--all-turns` in that case. The report prints aggregate metadata only and does not
modify sessions; only `usage publish` writes to GitHub. The Cursor stop hook can update a
description this conversation already published, as the Cursor section describes.

Never publish raw sessions, prompts, tool output, source paths, or turn/response
IDs. Recovery-note session links follow their separate [publication rule](delivery.md#recover-an-unfinished-pr).

## PR execution provenance

The required `provenance` object records task source and requested, recommended,
and active model/effort. `task_source` is `description`, `issue`, or `pull_request`.
Each requested field is JSON `null` when intake establishes that the user did not
specify it; unavailable evidence is `UNKNOWN`. For example, a task with no requested
settings supplies `"requested_model": null, "requested_effort": null`. The current
provenance table omits the user-requested row when both fields are `null`; the hidden
history marker still records `Not specified`. A model-only or effort-only request
keeps the row and renders the absent component as `Not specified`. Unknown request
evidence keeps the row too. All eight keys remain required.

Add the optional integer `task_number` when `task_source` is `issue` or `pull_request`
and that issue or PR is in the PR's own repository; the helper links it in the Task
source row. Omit it for a task in another GitHub repository, which may be private.

For a Jira or Linear ticket whose key may appear in this PR, set `task_source` to
`issue`, `task_tracker` to `jira` or `linear`, and `task_key` to its key, such as
`MKT-1234`; withhold the tracker keys when they cannot be shared.

For an issue or PR without `task_number`, Ruby requires exactly one of:

- `task_url`: a shareable https URL, validated and rendered as a link.
- `task_url_omission_reason`: nonempty, single-line text explaining why the URL is
  unavailable or cannot be shared. The Task line displays this public-safe reason.

Retrieve the canonical URL through the tracker connection when intake gives only a key.
Ruby validates supplied metadata; the agent establishes availability and shareability.
Prompt tasks and numbered GitHub tasks take neither field.

With a number or key, the optional `task_relation` says how this PR relates to the
task: `fixes`, `part_of`, `follow_up`, or `refs`. Only a GitHub issue number takes `fixes`.

The Task line in Intent shows where the work came from:

| Provenance | Task line |
| --- | --- |
| `description` | `Claude prompt` or `Codex prompt`, from the writer's identity |
| issue `1234`, `part_of` | `GitHub #1234 · part of` |
| issue `1234`, `fixes` | `GitHub · fixes #1234`, which closes the issue when the PR merges into the default branch |
| `linear`, `MKT-1234`, `task_url` | `Linear MKT-1234`, linked to the supplied URL |
| issue with a Shortcut story `task_url` | `Shortcut 1234`, with the story number taken from the URL |
| issue or PR with an omission reason | `issue · URL omitted: Private task.` or `pull request · URL omitted: Tracker unavailable.` |

The optional `intent.task_understanding` is an object with one-line `goal` and
`done_when` strings, rendered as **Goal** and **Done when** under the Task line.
An optional boolean `confirmed` renders as **Confirmed by a person**.
Plain text from older callers renders there as **As understood**. Callers can omit
it; this prose belongs to Intent, not the provenance metadata allowlist.

Carry those values from intake; recommendations and host settings do not establish
a user request. Unrecoverable prior intake stays `UNKNOWN`, and old history is not
reclassified. Recommended and active fields accept allowlisted strings or `UNKNOWN`,
never `null`. Ruby validates the shapes; the agent establishes whether an absence is
known. The initial prompt is excluded. Provenance
carries no machine alias; put the public alias from `SHAKA_MACHINE_ALIAS`, or `UNKNOWN`,
in the [WIP Details Owner field](delivery.md#recover-an-unfinished-pr), never a hostname.

The recommendation records the plan. On a same-repository PR, `description` keeps the
recommended model and effort its provenance history recorded and reports
`recommendation_kept` when the supplied ones differ. Only a recorded `UNKNOWN` takes a new
value. Describe a changed plan in `task_history`.

The renderer also fills the workflow version with the commit the helper runs from,
because every commit between releases shares one version number. When the helper came
from `shakacode/shaka`, the row shows the short commit as a link to it on GitHub, such as
[`d2654ce`](https://github.com/shakacode/shaka/commit/d2654cedfe52975917112c450ebbd7e1bb75afc2).
A commit from a fork or an unrecognized source may not exist there, so the row shows its
full ID without a link. The source is the repository the installer recorded, or a direct
checkout's `origin` remote once one of its fetched `origin` branches contains the commit,
so a local commit is linked only after it is pushed.
For a managed installation, that commit is the revision the installer recorded; edits
to the installed copy afterwards go undetected, as they do in `shaka doctor`, and a
commit installed before it was pushed is linked anyway. For a
checkout the skill runs from directly, it is that checkout's HEAD. `(modified)`
follows the link when the skill's files differed from that commit at installation,
or, in a checkout, when Git reports changes or flags a skill file to skip them. When
no commit can be found, the row shows the release version instead, such as
`0.1.0.pre.1` (commit unknown).

The table shows the latest publication, so `description` also keeps a history in a hidden
marker in the PR body. It adds an entry, recording the PR head, whenever the Shaka skill version
cell or a route differs from the last entry; republishing the same values adds nothing. Once
there are two entries, **Execution details** lists them oldest first below its table. It
keeps the first entry and the 20 most recent, and says how many it omitted. The helper writes
this history; a details item titled `Provenance history` is refused, and so is a marker it cannot
validate, which publishes nothing until the marker is restored or removed. A PR published
before this history existed starts one at its next publication, and a fork's history is never
carried, because the fork author can edit it.

Native usage remains the observed execution record. Provenance does not accept
prompt text, reasoning, transcripts, local paths, run IDs, or arbitrary metadata.
Compare like tasks and coverage alongside quality, retries, delivery time, and
developer attention before drawing savings conclusions.

## Publisher attribution

For Codex JSON descriptions, walkthroughs, and replies, Ruby resolves the publishing
chat through `CODEX_THREAD_ID` and reads its latest native turn context. Missing or
`UNKNOWN` identity model and effort are filled from those settings. Description
`active_model` and `active_effort` use the same result. Concrete contradictions
stop publication. Reviewer reports and usage rows remain separate.

The header labels the model `(configured)`. Turn context records configuration;
saved response items and token records do not supply a served-model identity.
Missing, ambiguous, or unreadable session metadata leaves unavailable fields
`UNKNOWN` with a warning and reason. A new turn without context clears earlier settings.

For Claude Code publications, Ruby selects the newest valid transcript matching
`CLAUDE_CODE_SESSION_ID`. Usage discovery still rejects duplicate transcripts.
Ruby reads the served model and effort from the current turn's latest response
and ignores subagent responses. The model is the served one, so the header carries
no `(configured)` label. The provider stays as supplied. A note appears only when
the model or effort is `UNKNOWN`. A subagent shares its parent's session ID, so a
publication from one would carry the main chat's settings; subagents do not publish.

For Antigravity publications, Ruby reads that host's transcript and takes the model ID
and its effort from the current turn's latest response. The header labels the model
`(configured)`, and the provider stays as supplied. A turn without a response, a response
without a model, or an unreadable line anywhere in the transcript leaves the fields
`UNKNOWN` with a note.

Other hosts retain supplied attribution with an explicit unverified note until
a native publisher reader is available. So does a session that carries more than
one host's marker, such as Antigravity started from another agent's shell. Aggregate
usage rows cannot establish the current publisher's settings.
