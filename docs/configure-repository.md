# Set up Shaka for your team

<a id="configure-a-repository"></a>
<a id="use-shaka-across-projects"></a>

Set up shared settings so people working in the same repository use the same
checks, reviewers, and merge choices. Each repository keeps its own settings.
You can use one Shaka installation for all of them.

To try Shaka on your own first, choose **Just for me** in
[Start here](getting-started.md#2-set-up-your-project).

Examples use `/shaka`. In Codex, use `$shaka` instead.

<a id="before-you-start"></a>

## Required checks

Shaka uses the checks GitHub requires for the branch a PR targets, plus any you
list in Shaka settings. If GitHub requires none, the agent can suggest checks to
list. Shaka waits for listed checks on tasks using those settings, including an
explicit preview. GitHub enforces only its own list when you merge there.

You can use **Ask** without a required check. `auto` needs at least one.
See [required-check settings](settings.md#mergerequired_checks) and
[what happens if a check already fails](working-with-shaka.md#choose-a-merge-policy).

## Set up

Ask your agent:

```text
/shaka Set up Shaka for my team in this repository
```

The agent finds your existing checks, explains reviewer choices, and prepares a
separate setup PR. The handoff includes a prompt you can paste into a fresh chat
to [try the open PR on a separate task](settings.md#preview-settings-before-adopting-them).
Each trial uses **Ask**. Edit the setup PR and reuse the prompt on a new task to
try the updated settings. Trials use commands available on the task branch.
Hosted workflows added by the setup PR become available when the task branch
includes them.

Review and merge the first setup PR yourself on GitHub under the existing branch
protection. After it merges, ordinary new tasks use the shared settings.

For later changes, use [Choose your settings](settings-guide.md). See the
[built-in defaults](../skills/shaka/config/defaults.yml) and
[Shaka's own overrides](https://github.com/shakacode/shaka/blob/main/.agents/shaka/config.yml) for a working example.

## Files the agent prepares

| File | Purpose |
| --- | --- |
| `.agents/shaka/config.yml` | Your team's checks, reviewer choices, and merge settings |
| `.agents/shaka/bin/` | Scripts that connect Shaka to your existing setup and checks |
| `.agents/shaka.md` | A pointer to the settings for people browsing the repository |

Review the setup PR to see which files were added or updated. See the
[settings reference](settings.md) for optional files and exact settings.

You can use a [pinned Shaka gem](https://github.com/shakacode/shaka/blob/main/README.gem.md#validate-team-configuration)
to validate your team's settings and required scripts locally or in CI.

<a id="add-hosted-claude-review"></a>

For an optional GitHub review job, see [hosted Claude review](settings.md#hosted-claude-review).

<a id="run-the-scripts-in-a-ci-container"></a>

If your CI uses a container, see [standard command scripts](settings.md#run-the-scripts-in-a-ci-container)
for checkout ownership and script setup.

### Show where validation time goes

A PR's [timings](reference/timings.md) can split each validation run into its
phases, such as tests and lint, so you can see which one to speed up. When Shaka
runs a script, `SHAKA_PHASE_LOG` names the log file if Shaka can create one.
Have the script append one JSON line per phase:

```sh
start=$(date +%s)
status=0
bundle exec rspec || status=$?
echo "{\"phase\":\"tests\",\"duration_ms\":$(( ($(date +%s) - start) * 1000 ))}" >> "${SHAKA_PHASE_LOG:-/dev/null}"
[ "$status" -eq 0 ] || exit "$status"
```

The script records the phase even when the tests fail, then exits with their status.

Shaka keeps up to eight phases per run. A name starts with a lowercase letter,
then lowercase letters, digits, `-`, or `_`, up to 24 characters; Shaka skips a
line it cannot use. Shaka's own [`bin/validate`](https://github.com/shakacode/shaka/blob/main/bin/validate)
reports its phases this way.

Your test runner can also name the test classes that failed, so you can tell a
flaky test from a real failure. Append one line such as
`{"failed_tests":["CheckoutTest","Billing::InvoiceTest"]}`. Each name is a class
name of up to 64 characters. A run that names more than three classes records
none, because that many failures usually mean a broken change, not a flaky test.
When you ask your agent for a retrospective of PR timings, its report ranks the
classes named most often. A failed run counts there only when the PR later
committed the tree it tested, which is what happens when a rerun passes without
changes, the usual sign of a flaky test. Shaka's [`bin/run-tests`](https://github.com/shakacode/shaka/blob/main/bin/run-tests)
reports its failing classes this way.
