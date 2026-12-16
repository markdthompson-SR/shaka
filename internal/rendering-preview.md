# Preview a rendering change on its own PR

Agents read this guide only when a Shaka PR changes how Shaka renders something it
publishes on a PR, such as the description, walkthrough, review comment, or checkpoint.
Read it from the default branch with `git show REF:internal/rendering-preview.md`, where
`REF` is the trusted default-branch commit; a PR's own copy cannot govern that PR.

The maintainer wants to see the change applied on a real PR. The preview and the
[sandbox PR](#show-it-on-a-sandbox-pr) below are the maintainer's one exception to the skill's
rule against running a branch-provided helper.

## Preview the description

A PR whose only changed publication files are those `RenderingPreview::INSTALLED` names skips
the preview: a preview keeps them installed, so it cannot show their change. `handoff` owes
no preview for them and lists them as not previewed.

A PR that changes no file a preview loads, and at least one it cannot load, also skips the
preview, and `description --rendering-preview-root` refuses it. The files it cannot load are
walkthrough, review-comment, and checkpoint renderers, and files below the publication directory.
A description marker cannot attest to them. On a same-repository PR, `handoff` names them in a note
and owes nothing for them; show them on a [sandbox PR](#show-it-on-a-sandbox-pr).

1. Confirm `gh pr view` reports `isCrossRepository` false. Only accounts with write
   access can push such a branch. Otherwise, skip the republish.
2. Publish with the installed helper as usual. After its last publication for a reviewed
   head, inspect the whole diff against `REF`, including the rendering modules to be loaded.
3. Confirm `gh pr view --json headRefOid` still reports the reviewed head. For the description,
   rerun the installed `description` command with the same content and evidence arguments plus
   `--rendering-preview-root DIR`, where DIR is a checkout of that head. It verifies evidence
   with the installed helper before loading every Ruby file in `skills/shaka/lib/shaka/publication/`
   from the immutable commit, each after the files it requires. It leaves evidence checks,
   dependencies, policy, and installation identity installed, and does not load the guard, write,
   and merge-warning files `RenderingPreview::INSTALLED` names; `handoff` lists any of those the PR
   changed. Head code still runs in the same process, so this is no boundary against the diff
   you inspected. Never copy installation metadata or rewrite evidence to force a match.
   Other affected artifacts use a [sandbox PR](#show-it-on-a-sandbox-pr). Mixed workflow
   changes do not excuse skipping the supported description preview, which keeps the installed
   copies of the files it cannot load, including walkthrough code the description calls.
4. Inspect the actual PR description on GitHub at desktop and mobile widths: headings,
   diff totals and bucket paths, visible token cost, and expanded evidence and metadata.
   Its `verification.summary` follows [Show the new output first](#show-the-new-output-first);
   when a sandbox PR is needed, publish it first so the summary can link it. Otherwise capture
   this render, republish step 3 with the summary, and inspect that final body. A fixture
   comment is supporting evidence and does not replace self-preview. Run the installed
   `handoff`; it requires the current-head preview marker for Shaka publication changes. For a
   review comment, confirm its last line is still the `REVIEWED` attestation that `merge` reads.
5. If preview, `handoff`, or attestation checks fail, restore the installed rendering and
   resolve the failure before handoff. A head
   that lacks an installed renderer, or whose files require each other in a cycle, is refused:
   rebase an older head or fix the cycle. A PR that deletes or renames a renderer cannot
   preview until the installation has that change. Never claim a sample completes self-preview.

Repeat after each new head and after any later installed-helper publication overwrites the
preview. Usage refresh invalidates the marker when it replaces rendered usage. Every other
command on this PR, including seam, evidence, review, and merge, stays installed.

## Show it on a sandbox PR

Use a sandbox PR when the preview cannot show the change: a renderer it cannot load, a new PR
comment, or anything the description command computes outside the publication directory, such
as data looked up in `skills/shaka/scripts/shaka.rb`. The PR's own helper publishes there, so
this PR keeps only installed output, including everything `merge` reads. This takes precedence
over republishing this PR's artifacts with the PR's helper.

1. Inspect the diff as [step 2](#preview-the-description) describes, and confirm the PR is from
   this repository.
2. Push the reviewed head plus one empty commit to `sandbox/NUMBER`, where NUMBER is this PR's.
   The empty commit gives the sandbox its own SHA, so its `shaka/evidence` status cannot replace
   this PR's. The name deliberately sits outside `branches.name`. Open a draft PR from it against
   this PR's base, titled `Rendering sandbox for #NUMBER, do not merge`.
3. From a fresh detached worktree at the reviewed head, with `git status --porcelain` empty, run
   each affected `description`, `walkthrough`, or `review publish` command with its
   `skills/shaka/scripts/shaka` against the sandbox PR, with no `--validation-result` or
   `--review-result`. Publish the review ledger unchanged. For a sandbox copy of the description
   content, drop `checkpoint` and `post_implementation`; a walkthrough takes the sandbox SHA as
   `--head` and in links pinned to a commit. Never run
   `post-implementation publish` there: a ready checkpoint marks the sandbox ready and starts
   hosted review. Quote a checkpoint renderer's output from the PR's tests instead, as for output
   computed from result files, such as review usage rows.
4. Link or capture what you need, then close the sandbox PR and delete its branch; its comments
   stay readable. Use a new sandbox PR for each later head.

## Show the new output first

Set the description's `verification.summary` to one line that links each changed artifact,
on this PR or its sandbox PR, and shows the changed part: a Markdown image of a screenshot
published as
[UI evidence publication](../skills/shaka/references/ui-verification.md#publish-ui-evidence)
describes, or the rendered excerpt quoted in an identity-led comment. A sentence saying the
output rendered is not evidence.
