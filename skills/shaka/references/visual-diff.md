# Explain UI changes with annotations

For any change to an existing screen or page — including inserting new content,
moving elements, removing content, or changing spacing, copy, or styling — lead
with one annotated side-by-side Before/After image per affected viewport. Lead
with an annotated after capture only for a brand-new view with no comparable
before state.

## Inspect the comparison

1. Inspect every original before and after capture directly at full clarity —
   never only a downscaled strip or only the after shot — and compare the whole
   affected view, including surrounding content. Reject blank frames, unloaded
   embeds, or loading placeholders and recapture after waiting for them to settle.
2. Use the same route, viewport, theme, scroll position, test data, and interaction
   step when possible. Wait for fonts, images, and embeds to settle; prefer lossless
   PNG captures from the same renderer. Capture a taller viewport for below-fold changes.
3. Explain alignment limits when layout, animation, or live data differ. Annotations
   can explain a changed layout without claiming its captures are pixel-aligned.
   Retain desktop and mobile evidence for the views the change affects, and a short
   recording when timing or interaction matters.

## Annotate the captures

- Give each affected viewport its own labeled Before and After pair. Use matching
  crops when a full view would make text hard to read at GitHub's ~880px comment width.
- Keep normal colors and text readable. Draw thin outlines, numbered markers,
  arrows, and short captions so meaning does not depend on color alone. Label
  intended, unexpected, and unresolved differences specifically.
- Mark the regions that matter after inspecting the comparison. Keep captions
  and markers clear of important UI content.
- Preserve the captured pixels beneath overlays and flatten into a PNG for upload.

Build each side-by-side comparison from PNG captures with
`shaka ui-check compose --spec SPEC.json --output comparison.html`,
which fills [before-after-template.html](before-after-template.html) from pane-local
coordinates, inlines the images, and keeps the stage under about 1100px (`shot_width` 200–420):

```json
{
  "viewport": "/route · 390px mobile",
  "shot_width": 390,
  "shot_height": 620,
  "before": { "image": "before-mobile.png", "label": "abc1234 (main)", "caption": "Before state" },
  "after":  { "image": "after-mobile.png",  "label": "def5678 (PR)",   "caption": "After state" },
  "callouts": [
    { "title": "Added section", "detail": "Below header", "after": { "x": 20, "y": 140, "width": 350, "height": 180 } }
  ]
}
```

Open the generated HTML in a browser tool, screenshot `.stage` at 2x device scale
when supported, and inspect that final PNG at about 880px display width before
uploading to fix unreadable text, overlapping labels, or missed arrows. (Optional
per-side `image_width`, `crop_x`, `crop_y`, explicit `y` on all callouts, or
`label_position: "above"` adjust framing.)

Use a tool already available on the machine or in the project; installing software
or adding a dependency just for evidence needs the user's approval. When inputs are not PNG or no browser tool can open and screenshot the local HTML
cleanly, recapture as PNG or annotate with an existing image tool (such as ImageMagick).
If no annotation tool is available either, publish the clearest labeled before/after pair
(or labeled after capture for a brand-new view) in `captures` with specific captions and
explain the limitation in the UI check body.

## Publish the comparison

When you have an annotated lead image (comparison or after-only), put it in
`ui-check`'s `captures`, move its raw source capture(s) to `originals`, and leave
those paths out of `body` so `ui-check` places the lead image above collapsed
details automatically. Label compared revisions, route/state, viewport, and
alignment limits. A historical example names its original revisions and is a
presentation trial, not fresh verification of that PR.

Inspect every source capture and every final annotated PNG for private data,
unrelated screen content, error pages, and loading placeholders before publication.
Follow the [capture upload procedure](ui-verification.md#publish-ui-evidence),
then read the comment back to confirm capture URLs. After a material change,
refresh affected captures, annotations, and any diagnostic images, or explain
which evidence remains applicable.

## Optional pixel diagnostics

An exact difference can help investigate subtle color or opacity changes and
unexpected differences outside callouts. Include a local diagnostic image in
`originals` (labeled as a pixel diff) so `ui-check` folds it beside the source
captures, or link an already-hosted image in separate expandable details, with
an explanation of what it helps inspect.

Generate one when captures show the same rendered state at the same size.
ImageMagick still produces a result for different sizes; check the printed sizes
before comparing:

```sh
magick identify -format '%f %wx%h\n' before-desktop.png after-desktop.png
magick compare -metric AE before-desktop.png after-desktop.png diff-desktop.png
```

`compare` fades unchanged pixels and paints changed ones red. It prints the changed
pixel count and exits 1 when images differ; an error also needs inspection.
Moved text, antialiasing, and rendering noise can dominate the result.

When near-identical colors obscure a useful comparison, an additional image made
with `-fuzz 2%` can reduce noise. Label it filtered and retain the exact comparison:
a filtered image can hide a subtle change. Neither changed-pixel counts nor
annotations establish correctness or replace the manual pass and tests.
