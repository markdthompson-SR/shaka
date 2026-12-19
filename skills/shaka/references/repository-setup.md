# Configure a repository for Shaka

## Try Shaka privately in one clone

When the user explicitly requests a private trial and the trusted default branch
has no Shaka seam, run `seam private inspect --root DIR` at intake and after
outside Git updates. Infer commands from project instructions, scripts, and CI.
Show each proposed command with its source; ask only for consequential unknowns.
Use the saved absolute installed helper path throughout, with no PATH edit.
When `~/.agents/shaka/config.yml` exists, run the setup command below with `--plan`
first and show its `config` and `prefilled_keys` with the commands; it writes nothing.
If `prefilled_keys` lists `review.local_review_agents`, show that list in place of
[offering local reviewers](#offer-local-reviewers), and pass `--local-review-agent`
only when the user asks to change it. Add `--no-personal-file` to both runs when the
user asks to skip that file. Setup refuses a personal key it cannot use and names it.
Generate local settings:

```bash
shaka seam private setup --root /path/to/repository --ref DEFAULT_BRANCH_SHA \
  --setup-command 'bin/setup' --test-command 'bin/test' \
  --validate-command 'bin/validate' --review-policy none
```

Replace the example commands with executable commands found in that repository.
Supply `--ci-review-job NAME` with a matching review policy when a real CI review
job exists. [Offer local reviewers](#offer-local-reviewers) before running setup. If the repository defers hosted CI, supply
`--validate-local-command COMMAND` and `--trigger-hosted-ci-command COMMAND`
together. The private generator reuses the normal new-layout wrappers and records
Ask and defaults `wip.include_checkout_path` to `false`. A personal setting can override
that default. Check the effective value with `--plan`. With the default, WIP Details show
`REDACTED` for the checkout path and keep any supported session link. Local files remain local while the PR
records permitted settings, with sensitive configuration fields marked `REDACTED`.
A local `merge.preference` cannot establish merge authority. An explicit
task instruction may authorize Auto separately. Private setup cannot set fallback
required checks because they require a trusted source. The agent must verify
that `--ref` is the current default-branch commit; Ruby only checks that it is a
full commit SHA. Private settings do not grant trusted policy,
public-comment trust, or merge authority. Under Ask, the user's approval of a named
head still lets `merge` run. It takes no policy from the private settings and applies default limits,
an independent review, the checkpoint, and GitHub's gates. The one exception adds a gate: the private
`merge.hold_labels` hold the PR as well as the default `hold`.

After setup, run `seam private inspect --root DIR` and
`seam private check --root DIR --ref DEFAULT_BRANCH_SHA`. The latter reports
complete local commands with `mode: private/local`, `grants_policy: false`, and
`grants_merge_authority: false`; ordinary `seam check --ref` stays trusted-only.
Continue into the feature task with the project's existing commands, without a
team setup PR or manual YAML edit. Run the
existing feature guard before staging and publication, and retain settings-bound
validation and review evidence. Default to Ask and preserve GitHub's required
checks, approvals, review threads, and queue rules. Private settings cannot supply
fallback required checks or public-comment trust. Keep team adoption a separate
explicit request, not a prerequisite for this task.

Setup prepares a copy under the clone's common Git directory, adds the anchored
`/.agents/shaka/` exclusion to its `info/exclude`, then writes the worktree's
`.agents/shaka/` files. Run `shaka seam private inspect --root DIR` when resuming
work or after outside Git updates; it captures edits to a complete private tree and reports tracked
team adoption before replacing any recovery copy. `shaka seam private list --root DIR`
lists copies even after a linked worktree is deleted. To compare one, run
`shaka seam private restore --root DIR --id ID --to /outside/inspection/path`.
Restore refuses destinations inside any Git worktree, so it is only for comparison.
A `previous` copy
is also available with `--previous`. If an interrupted rotation leaves no `current`,
default restore uses `previous` and reports that source. Each worktree gets an assigned local identity;
re-creating a deleted worktree at the same path starts a new copy without replacing
the old one.

### Start another worktree with private settings

Private settings belong to one worktree. Before the first edit in a new worktree of
a clone whose default branch has no Shaka settings but whose private copies
`seam private list` reports, run `seam private inspect --root DIR` in the worktree
whose settings to carry forward, when it still exists, so its latest edits reach its
copy. Run `seam private list --root NEW_DIR`, choose that copy by its `path` and
`time`, then seed the new worktree:

```bash
shaka seam private setup --root /path/to/new-worktree --ref DEFAULT_BRANCH_SHA --from ID
```

`--from` copies every file in that copy, including custom prompts, and accepts no
command or review options. The new worktree gets its own identity and copy, so later
edits in either worktree stay separate. Seeding refuses a copy that holds a symbolic
link and names it; run setup with its options in the new worktree instead. After an
interruption, rerun the same command; if it refuses a partly written file, follow
[private setup recovery](#recover-private-setup).

## Recover private setup

If setup is denied or interrupted, report the failed path the error names and
use normal host approval when needed to fix access. Inspect the
copy and retry setup with the same options after fixing access; a matching partial
installation resumes. Changed options, or a Shaka update that changed the generated
defaults, leave a differing prepared copy, so setup refuses to replace it. Compare
that copy and move it to a safe location before starting fresh with corrected options.
After `git clean -fdx`, setup refuses to replace a recovery copy that differs
from the generated defaults. Run `private inspect` after editing private files
and before cleaning: edits made since the last inspection cannot be recovered
once clean deletes them. Restore the copy to an outside inspection path, compare it, then
copy the chosen files back into `.agents/shaka/` only when no tracked team settings
exist. Run `private inspect` again and continue with the recovered seam. To start
fresh instead, move the old common-Git recovery directory to a safe location
before rerunning setup; that deliberate move removes it from `private list`.
The clone-wide exclusion can hide newly added team files after adoption. Inspect
all linked worktrees, stage intended team files with `git add -f` while the rule
is active, and remove the exact
`/.agents/shaka/` rule from the common `info/exclude` once none still uses private
settings. Keep any other exclusion lines.
The common Git directory is the recovery boundary: deleting it loses the copies.
Direct edits overwritten by an outside Git update before `inspect` sees them may
also be lost.
If a required wrapper is missing, or an optional pair is incomplete during setup,
`private inspect` reports `partial` and leaves the last complete recovery copy
untouched. Compare and save any new edits separately before `git clean -fdx`;
restore a complete tree before inspection can capture edits again. After setup
completes, removing both optional wrappers is a supported private choice.

## Work without settings

Declining both setups leaves the repository without settings; the task keeps its
publication flow. Run each step as the workflow describes, leaving out `--ref` and
`--settings-ref` where a command accepts that, such as `description`, `walkthrough`,
`pr`, and `review run`. Pass `post-implementation run` the default-branch commit as `--ref`.
Commands that need settings refuse; replace each one where a substitute exists:

- Validate with the project's own test and lint commands and cite them in `verification`.
- Pick the reviewer by hand from the [reviewer order](review.md#choose-a-local-reviewer).
- The user merges through GitHub's merge control.

Record each refusal and continue. Name every refused step in the description's
`not_verified` line and in the final report.

## Publish team configuration

Use this procedure when asked to set up Shaka in a repository. The
[configuration reference](https://github.com/shakacode/shaka/blob/main/docs/settings.md) defines every setting
and standard script; keep those definitions there.

1. Verify the repository identity, visibility, default branch, and any existing `AGENTS.md`.
2. Inspect existing setup, test, validation, and CI commands. Reuse them in small
   `.agents/shaka/bin/` wrappers; include any existing fast validation or staged CI
   capability when useful. Shaka's own [scripts](https://github.com/shakacode/shaka/tree/main/.agents/shaka/bin) are examples
   in `.agents/shaka/bin/`.
3. Establish review jobs from their actual workflows and merge authority from
   the user's instructions. Keep Ask when no broader authority exists. Check whether
   GitHub requires checks on the base branch: count `required_status_checks` rules
   with `gh api "repos/OWNER/REPO/rules/branches/BRANCH" --jq '[.[] | select(.type ==
   "required_status_checks")] | length'`, and read classic branch protection under
   **Settings → Branches** or the PR's `baseRef.refUpdateRule`. When GitHub requires
   none, or the rules API returns 403 `Upgrade to GitHub Pro or make this repository
   public` (a private repository on GitHub Free), do not stop. Offer the names
   `gh pr checks` reports on a recent PR, recommend the one that runs the full
   validation, and pass each one the user confirms as `--required-check`. Take names
   from that output, not from job names inside a CI config: CircleCI, for example,
   reports one check per workflow. Explain that Shaka, not GitHub, then enforces them.
   If the user wants no required checks, continue with merge preference `ask` and
   say that Auto merge needs at least one.
   [Offer local reviewers](#offer-local-reviewers) for `seam init`.
   When no CI review job exists, offer the packaged
   [Claude review workflow](../config/claude-code-review.yml). If the user accepts, copy it
   to `.github/workflows/claude-code-review.yml`, pass `--ci-review-job claude-review`, and
   list creating the `CLAUDE_CODE_OAUTH_TOKEN` repository secret as a step the user
   completes before merging. Offer the same template to replace an existing Claude review
   workflow that lacks its `depth` step.
4. Prepare the files with the trusted installed helper. `seam init` creates
   version-one configuration in `.agents/shaka/`.
   For an older contract shape, use the [migration procedure](migration.md#migrate-an-older-contract).
5. Inspect the generated diff, run its checks, and commit it. When the default
   branch has no seam yet, follow [the first setup PR](#review-and-merge-the-first-setup-pr)
   path to review it before publishing and hand it to the maintainer. A migration
   keeps the normal workflow gates. Ordinary tasks use the new policy after it
   merges. Separate tasks can select an explicit preview.
6. After the setup PR merges, offer to choose the repository's `high_risk_areas` and
   `merge.auto_merge_max_risk` from the shared
   [settings reference](https://github.com/shakacode/shaka/blob/main/docs/settings.md); until then the
   packaged defaults apply.

For a repository whose commands and review job match this example, the initializer
is:

```bash
"$HOME/.agents/skills/shaka/scripts/shaka" seam init \
  --root /path/to/repository \
  --setup-command "bin/setup" \
  --test-command "bundle exec rake test" \
  --validate-command "bin/validate" \
  --review-policy meaningful_changes \
  --ci-review-job claude-review
```

Use the helper under the skills directory passed to `bin/install`; this example
uses `~/.agents/skills`. Replace every example command with the repository's
actual command. If no CI review job exists, use `--review-policy none` and omit
`--ci-review-job`. Meaningful
implementation still gets local review. The initializer refuses to overwrite
conflicting files. Add `--required-check NAME` for each confirmed check GitHub does not
already require.


## Offer local reviewers

Run `shaka doctor --host HOST` and read its Reviewer CLIs check. Offer each
reviewer CLI it reports on PATH except OpenCode, putting one from a provider other than the
current host first. Pass each reviewer the user accepts,
in that order, as `--local-review-agent PROVIDER/FAMILY`. Omit the flag when none
is installed or the user declines. OpenCode needs a model the flag cannot carry, so point a user who
wants it to [the settings guide](https://github.com/shakacode/shaka/blob/main/docs/settings.md#model-and-effort-values)
to add it after setup.

## Review and merge the first setup PR

When the default branch has no Shaka configuration, review the setup PR under
the repository's existing policy. Its proposed settings cannot govern its own
review or merge. Reserve [settings previews](settings-preview.md) for separate tasks.

1. Validate with `shaka seam check --root . --local` and the new wrapper scripts.
   The local check proves syntax only.
2. Choose the local reviewer by hand with the
   [usual selection rules](review.md#choose-a-local-reviewer), treating the
   reviewers `shaka review run` supports as the list, in this order:
   `claude`, `codex`, `grok`, `agy`. The same-provider and
   fresh-session fallbacks still apply. `shaka review run` needs no seam.
3. Fix its findings, then push and open the setup PR against the default branch,
   since later `--ref` reads come from there. Record in the PR that you used
   the fixed reviewer order because the repository had no trusted seam.
4. Without a trusted `review.ci_review_wait`, wait for the required checks and for
   each configured CI review job that runs on the PR. Read findings only through
   `shaka comments`; the default branch may not trust that CI reviewer yet, so
   name any withheld CI review for the maintainer instead of reading it another
   way. Advisory bots stay advisory.
5. Do not run `shaka merge`, and do not merge with `gh pr merge`. Once checks and
   review pass, name the head SHA and hand the PR to the maintainer. The setup adds
   executable wrappers and merge policy, so ask them to review those files before
   they merge it on GitHub under the repository's existing protection.

At handoff, offer this copyable prompt for a separate chat. Substitute the actual
setup PR URL and use the host's Shaka invocation:

```text
/shaka <task or issue link>
Use settings from <setup PR URL>. Keep merge preference Ask.
```

Explain that the setup PR can stay open while the team tries its settings. Each
new task started with the prompt pins the PR's current commit. After the setup
PR merges, ordinary new tasks use the default-branch settings.


## What `seam init` writes

Supply `--root`, `--setup-command`, `--test-command`, `--validate-command`, and
`--review-policy`. Unless review policy is `none`, supply `--ci-review-job` for
an actual job; repeat it for additional jobs. Supply `--required-check` for each
check the user wants gated beyond what GitHub requires; see
[`merge.required_checks`](https://github.com/shakacode/shaka/blob/main/docs/settings.md#mergerequired_checks). With no
required checks at all, keep merge preference `ask`.

The initializer writes `.agents/shaka/config.yml`, the three required wrappers in
`.agents/shaka/bin/`, and the `.agents/shaka.md` pointer. The YAML holds `version`,
`review`, `merge`, the default `branches.name`, and `wip.include_checkout_path: true`.
Each wrapper finds the repository root with Git, so it runs the same from any
directory and from a linked worktree; `--root` must therefore be the Git worktree
root. The initializer checks write access before writing anything. Where Git ignores file modes,
as on Windows, it also stages the wrappers a first setup creates so the commit records them as executable, and says so;
inspect those with `git diff --cached`. It defaults to Ask. Add `--merge-preference auto`
only with established authority, `--base-branch` for another base, and
`--required-check` for seam-declared checks, and `--local-review-agent` for each
accepted reviewer. Add reviewer models, efforts, prompt files, and `repo_prefix`
by editing the YAML afterward. Set `wip.include_checkout_path` to
`false` only when the user asks to hide the checkout path.
If the repository already uses `AGENTS.md`, it may point to its requirements
there; Shaka does not require that file.

Shaka parses commands as argument lists. Put pipelines and other compound shell
behavior in repository scripts.

## Refresh the pointer file

Init and migrate never rewrite an existing `.agents/shaka.md`. To refresh it for the
installed Shaka version, write the output of `shaka seam pointer --readme` to that file
and publish it as its own configuration PR, passing `--flow migration` to
`evidence guard`; the diff shows any repository edits it replaces.

## Required validation inputs

When `evidence verify` reports `repository validation used command arguments`,
keep that run as diagnostic evidence. It does not satisfy repository validation.

Add durable file-to-spec rules to the existing repository selector invoked by the
fixed validation wrapper. For example, extend its existing case statement:

```bash
app/new.rb)
  printf '%s\n' spec/new_spec.rb
  ;;
```

Keep unknown changed files fail-closed and preserve every required lint, security,
and other check. Review each coverage rule against the changed files. Do not
persist task-specific exclusions such as `--no-spec-for` defaults. If coverage cannot be expressed safely, keep validation blocked.
Do not use `eval`, shell command strings, executable overrides, or external
untracked mapping inputs.

Review the selector changes, then run `evidence run --command validate` with the
task's existing root, trusted ref, and repository flags, without trailing arguments.
Continue the workflow's Verify phase for current-head binding and review.

If the repair requires changing the fixed validation wrapper, use a separate
setup/migration PR.

## Validate the configuration

While editing, check the current checkout:

```bash
shaka seam check --root . --local
```

For a task's trusted policy, resolve the repository's default branch to an
immutable commit and use that SHA:

```text
shaka seam check --root . --ref FULL_DEFAULT_BRANCH_SHA
```

A PR's proposed policy cannot grant that PR new authority. `--ref` reads policy
and optional script availability from the trusted commit, then validates the
scripts in the candidate checkout. If that checkout predates the entire command
directory, ordinary tasks use trusted copies. Otherwise the report omits optional
scripts missing from the checkout. A [settings preview](settings-preview.md) uses
the pinned settings and requires wrappers in the task worktree. Inspect changes
to scripts before executing them.
`--local` checks candidate settings. Omitting both flags runs that same check
with a warning. Combining the flags is an error.

The JSON output includes derived `commands` and `validation` fields. They describe
the result; do not copy them into the YAML. Even trusted output reports
`grants_merge_authority: false`: the agent still establishes authority and checks
live GitHub state.
