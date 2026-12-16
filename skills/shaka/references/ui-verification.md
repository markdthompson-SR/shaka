# Verify a UI change

For UI changes, read this procedure before review and publication. Keep the workflow's validation,
review, publication, and Finish gates; these procedures supply the evidence
those gates require.

## UI changes

Skill point, before using the change by hand: run the saved helper's
`companions ui-verification#ui-changes --root DIR --ref SHA` and follow it as
[skill points](companion-skills.md#skill-points) describe.

For UI changes, meaning anything a person sees on screen other than command-line output,
use the change by hand on the head you will push, and capture before and after screenshots
on desktop and mobile, adding a short video when interaction or timing matters. Wait for fonts,
images, and embeds to render, inspect every capture you will publish (raw and annotated), and
compare the whole affected view for unexpected changes.
In standalone Antigravity desktop chats, use the built-in `browser` subagent for interactive UI checks and screenshots when available.
Follow [visual-diff.md](visual-diff.md) to choose and annotate each lead image: compose an
annotated Before/After side-by-side per affected viewport with
`ui-check compose --spec PATH --output PATH` for changes to an existing view (or use its
documented fallbacks and brand-new-view rules). Label intended and unexpected changes, and
explain any alignment limits. Exact pixel differences are optional
diagnostic evidence; put them in collapsed details when useful.
After a later commit that changes runtime behavior, repeat the manual pass and refresh
the affected captures and annotations, including any diagnostic differences.
Read the current public
[verification guide](https://github.com/shakacode/shaka/blob/main/docs/reference/pr-record.md#visual-evidence) for examples when deciding what evidence a
change needs. Follow this installed workflow if the current public guide differs.

## Publish UI evidence

Check captures for credentials as part of the workflow's privacy inspection.
Publish them with the saved helper's
`ui-check OWNER/REPO NUMBER --head SHA --content-file PATH` (GitHub CLI 2.99 or later). The
content JSON holds `identity`, the Explain writer fields; `body`, the verification note;
`captures`, each `PATH#ALT TEXT` for lead visuals and videos (a video takes its path alone);
optional `originals` (`PATH#ALT TEXT` raw images folded automatically into collapsed details
when `captures` includes at least one lead image; leave `captures` and `originals` out of `body`
in this mode); and optional `retire` and `earlier`. List in `earlier` the comment IDs of this PR's open UI
checks posted before this command, which it cannot recognize alone. Without `originals`, reference a
capture's path in `body` as a Markdown image to place it (unreferenced captures are appended). The command adds the writer line and the heading that links
the head, confirms each capture is linked, and folds this account's earlier UI checks.
With a GitHub App installation token, `ui-check` stops with the app-token refusal before uploading.
Keep the captures and publish them from a session signed in as a person.
Label captures with the tested revision.
For a newer head, `body` covers only what you checked at that head. When an earlier
check shows a capture `body` leaves out, the command carries that check's text into a
collapsed history labeled with its revision; history is not evidence for the new head.
Name each view the newer commits leave unchanged and refresh captures for every affected
view. List an earlier capture's URL in `retire` when a new capture replaces it. The
history then marks it replaced, or drops its check once none of that check's captures
remain pending. A check with no pending capture is not carried, so repeat any note it
holds on why a capture could not be published. When the result lists `unavailable` folds, fold those with `review collapse`.
Once you resolve a preview for the description, whether through `deployment: auto` or a
URL you supply, repeat the manual pass against it, or record on the PR why not.

