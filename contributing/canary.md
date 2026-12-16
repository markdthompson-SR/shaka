# Run Shaka's canary

Canary tests Shaka by opening and checking a pull request in a sandbox repository.

Open the Actions job for the Shaka commit you want to verify. If **Notice
when the canary is not configured** succeeded, the job can pass without
running the test. For a cancelled job, check whether the
headless task started.

Verify that the job and all four steps passed.

- **Run the fixed task headless**
- **Check the canary pull request and write the summary**
- **Publish the summary and close old pull requests**
- **Fail the run when a check failed**

The workflow summary reports the Shaka commit, failed checks, and a link to
the sandbox pull request when available. For a step that failed to run or
publish, inspect that step's log.

If Shaka finds a previous canary pull request, the workflow summary compares
the descriptions, elapsed time, and spend. Shaka also posts the summary on
the pull request when publication succeeds. The first run has no comparison.
Missing amounts appear as `UNKNOWN`.

The checks catch rendering failures. Open the sandbox pull request to judge
the description yourself.

The description check requires the AI spend on the model line and the
current head's intervals in Timings, from
[issue 899](https://github.com/shakacode/shaka/issues/899).

A manual run starts immediately and tests the selected ref. Choose `main`
to test merged code. A push waits until about an hour after the previous
agent start, even if that attempt failed or was cancelled. A newer run
cancels the one in progress.

## Set it up once

Use GitHub to create the sandbox and set the Actions variable and secrets.

1. Create an empty repository. `shakacode/shaka-canary` is a clear name.
   Set the default branch to `main`. Keep other work out of it.
2. Copy [`templates/shaka-canary`](https://github.com/shakacode/shaka/tree/main/templates/shaka-canary)
   to that repository's root, commit, and push to `main`. The
   `.agents/shaka/` files come from `shaka seam init` with review `none`
   and merge `ask`. Validation runs one Ruby file, with no gems.
3. In `shakacode/shaka`, set the Actions variable `SHAKA_CANARY_REPO` to
   `owner/name`.
4. Set the secret `SHAKA_CANARY_MODEL_KEY` to a Cursor API key from the
   Cursor dashboard. Preflight receives `SHAKA_CANARY_MODEL_KEY` to check
   that it is set. The agent step receives it as `CURSOR_API_KEY`.
   The separate Cursor installer step receives neither the model key nor
   the sandbox write token.
5. Set the secret `SHAKA_CANARY_TOKEN` to a user-owned personal access token that can clone the
   sandbox, push branches, and open and close pull requests.
   `gh repo view OWNER/REPO --json viewerPermission` must report `WRITE`,
   `MAINTAIN`, or `ADMIN`. A blank permission fails `doctor --brief` and the canary
   goes red. GitHub App installation tokens are unsupported here.
   If the token's user identity cannot be read, previous elapsed time stays
   `UNKNOWN`. Reviewer CLIs on the runner are a separate gap,
   [issue 796](https://github.com/shakacode/shaka/issues/796).
6. Optionally set `SHAKA_CANARY_KEEP` to how many open canary pull
   requests to keep. The default is 5. The workflow closes older eligible pull requests.
7. Use Actions → Canary → Run workflow to try it. Do not merge the canary
   pull requests. `main` should stay the template so every run repeats the
   same task: add `farewell`, its test, and one docs line. Each Actions
   attempt uses the branch Shaka's claim command names for `run-ID-ATTEMPT`,
   currently `shaka-canary/ad-hoc-run-ID-ATTEMPT`. Checks and cleanup consider
   only pull requests from the sandbox itself with that branch format or
   the older `shaka-canary/run-ID-ATTEMPT` format.

Review is `none` in the template so the sandbox can finish without
reviewer CLIs. Turn review on after a reviewer key exists if you want the
canary to exercise that part of the workflow.
