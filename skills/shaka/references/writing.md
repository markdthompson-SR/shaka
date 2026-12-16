# Shared writing rules

- Use these rules for PR descriptions, checkpoint reports, and other publication prose.
- When trusted `AGENTS.md` exists, read its writing preferences and any Markdown
  style file it explicitly points to. Those preferences take precedence; current
  task instructions can refine them.

## Plain language and organization

- Lead with the outcome the reader notices. Support claims with a source or
  observation. Give measured times for speed claims. If nobody measured the
  effect, name what changed and what remains unknown.
- List distinct findings. Number steps when order matters or readers need to
  refer to them.
- Give each sentence one idea, a short subject and a verb. Name the actor.
  Open with a noun instead of "it", "this", "that", or "such". Keep the articles
  and verbs a reader needs to follow a shortened instruction.
- Give the action to whoever performs it. A repository cannot "see" a result.
  - Instead of: “A repository can now name the providers whose reviewers read
    every commit, and see on the PR when one could not.”
  - Write: “Maintainers can now list the AI providers that review every commit.
    When one cannot review, the review comment says so.”
- Put a condition before the action it limits. Split long qualifiers into their
  own sentence. Keep uncertainty that affects a decision.
- Cut announcements, repeated conclusions, stock contrasts, and transitions the
  order already makes clear. Drop trailing claims such as "improving reliability"
  unless you can name the failure prevented.
- Use familiar words and consistent names. Explain project terms through the
  behavior they name. Replace metaphors and filler with a concrete verb.
- When editing report prose, preserve quoted text, field names and required headings.
- Write a question for a person by the
  [question rules](delivery.md#when-the-agent-asks-questions).
- Explain a PR's problem and benefit for a maintainer who has not read the issue or design.
  For preparatory work, connect this part to the later user outcome.
- Keep exact commands, identifiers, risks, and evidence intact.
- Delete greetings, praise, and claims of significance that add no information.
  State each visible conclusion once; different wording or labels do not add meaning.
- Describe observable behavior in plain terms. For example:
  - Instead of: “Tier 3 needs a bounded reader for native events.”
  - Write: “We need to test whether agents follow the PR workflow, including waiting
    for merge permission. The PR reads Codex’s reported activity for those tests.
    Running and grading the full workflow remains future work.”
- Keep explanations proportional to the change. Keep the average sentence under
  about 15 words; no sentence should need more than 25. Keep paragraphs to about
  four sentences when prose is useful.
- Revise by deleting first. Ask whether the intended reader will follow each sentence.

## Squash commit messages

- After the outcome, name the failure the change ends.
- State the outside fact behind a change before the change, such as "Windows
  ignores shebang lines."
- When three or more changes touch one area, give the area a short label line
  and list one change per bullet. List known limits and follow-up issues the
  same way, each bullet a full sentence with its own verb. Put a blank line
  before each label line, or the helper joins it to the bullet above.
- Say what each change does, not what the diff adds. Name another PR or issue
  only with what it did, since a bare number means nothing in `git log`.
  - Instead of: “It shows one before-and-after rewrite from #1242.”
  - Write: “Squash messages now replace internal terms with what each part
    does.”
  - `squash-message` and ready checkpoint publication list each standalone
    `#N` or `owner/repo#N` reference but the PR's own under
    `squash_message_references`. Keep a number that a closing keyword
    introduces, such as `Fixes`, `Closes`, `Resolves`, or `Part of`, and
    ignore one inside a URL. When another number lacks what that PR did, add
    it or drop the number, then publish again.
- Replace internal terms with what the part does.
  - Instead of: “Without a job, only a leader Ruby has not reaped is ended,
    through Ruby's own handle.”
  - Write: “When no job is available, a stop ends only the process Shaka
    started for the check, and only while Ruby still holds its handle.”
