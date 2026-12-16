# Documentation

Shaka is a skill for AI coding agents. Give your agent a task and get a pull
request (PR) with checks and review results. By default, you decide whether it merges.

![A Shaka pull request opens with "Recommendation: Merge". Below it come what changed and why, the proof (tests passed, independent review, screenshots), the risk and what was not verified, and Merge or Revise buttons. Callouts read: starts with the answer, every claim has evidence, you decide.](img/pr-at-a-glance.webp)

Use the PR's evidence to decide whether to request changes or merge. Run a
retrospective to compare results across completed PRs.

Shaka is mostly Ruby. About 84% of the installed skill's lines are tested Ruby
code that your agent runs without reading. The agent starts each task with about
12,400 words of instructions and loads other procedures as needed.
[See the numbers](architecture.md#most-of-shaka-is-ruby).

Ask your coding agent to install Shaka:

```text
Install Shaka from https://github.com/shakacode/shaka
Use the latest published stable release (1.0.0 or later). If none is published, install from source
```

Then open your project in the agent and give Shaka a small task. For example:

```text
/shaka Fix search when the query contains an apostrophe
```

Replace the example with your own task or an issue link. In Codex, use `$shaka`
instead of `/shaka`. For Pi, load the installed skill.

<a id="why-use-shaka"></a>
<a id="start-here"></a>
<a id="what-to-do-first"></a>

[Start here](getting-started.md) covers setup and checking your installation.
If you need a practice project, follow [Shaka in pictures](shaka-in-pictures.md).
[Watch the demo](https://www.youtube.com/watch?v=T6Fstx2fGJI).

<a id="configure-and-understand"></a>
<a id="learn-as-you-go"></a>
<a id="set-up-when-you-need-to"></a>
<a id="look-deeper"></a>

<a id="reference"></a>

## Find help

Ask your agent for topics and prompts, or choose a guide below:

```text
/shaka help
```

Name a topic, for example `/shaka help settings`, or ask a specific question.
From a terminal, run the installed helper with `help`. The path is in
[Verify and update](manual-installation.md#verify-and-update).
Run `shaka help` when `shaka` is on `PATH`.
On native Windows, a checkout install uses the PowerShell example in that section.
The extensionless launcher does not start there.
Use a native Antigravity plugin from chat with `/shaka help`.

| I want to… | Guide |
| --- | --- |
| Plan work, review an existing PR, or give feedback | [Working with Shaka](working-with-shaka.md) |
| Choose who merges | [Choose a merge policy](working-with-shaka.md#choose-a-merge-policy) |
| Review the result and learn from completed PRs | [Review the PR and improve the process](pr-verification.md) |
| Choose reviewers or change settings | [Choose your settings](settings-guide.md) |
| Set up Shaka for my team | [Configure a repository](configure-repository.md) |
| Fix a setup problem or resume unfinished work | [FAQ](faq.md) · [What to expect from Shaka](expected-experience.md) |
| Understand token use, cost, or timing | [Usage and cost](reference/usage-and-cost.md) · [PR timings](reference/timings.md) |

<details>
<summary>More guides</summary>

- [Coding agents](coding-agents.md), [manual installation](manual-installation.md), [updates](migration.md), and [forks](fork-and-hack.md)
- [Settings reference](settings.md), [workflow and safeguards](workflow.md), and [writing preferences](writing-preferences.md)
- [Releases after merge](releases-after-merge.md)
- [Control towers](control-towers.md) and [repository catalog](repository-catalog.md)
- [How Shaka is built](architecture.md), [PR trials](trying-pr-versions.md), and [Contributing](../CONTRIBUTING.md)
- [AI evals](articles/review-process-study.md) that measure AI review, and
  [AI comparisons](articles/claude-code-team-review.md) of Shaka with other people's advice

</details>

<a id="start-a-task"></a>
<a id="for-open-source-repositories"></a>
