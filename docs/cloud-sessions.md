# Cloud sessions

Run Shaka in a cloud agent, such as Claude Code on the web or a Cursor cloud
agent, to keep work going while your computer is off. A cloud agent can make
changes and open a PR when it has the tools and repository access Shaka needs.
If it cannot run a required review or check, it should report what remains and
stop before calling the PR ready.

Once a PR exists, you can [resume it locally](working-with-shaka.md#resume-unfinished-work).
Before the first push, continue in the cloud chat and its checkout. See
[reviewers in the cloud](#reviewers-in-the-cloud) for the reviews that can run there.

## Claude Code on the web

Claude Code sessions on claude.ai/code start in a fresh container each time, so
Shaka is not there unless the cloud environment installs it. The container also
ships Ruby 3.3, and Shaka needs Ruby 3.4. Give the environment a setup script so
`/shaka` is ready in every new session. Ask Claude in a cloud session:

```text
Add a setup script to this cloud environment that installs Ruby 3.4 and Shaka for Claude Code
```

To add the script yourself instead, open the cloud environment
menu in the session's title bar, choose **Edit**, and paste this under
**Setup script**:

```bash
#!/bin/bash
set -euo pipefail
# Shaka needs Ruby 3.4+; the image ships 3.3.
MAKE_OPTS=-j8 RUBY_CONFIGURE_OPTS=--disable-install-doc /opt/rbenv/bin/rbenv install -s 3.4.10
export PATH=/opt/rbenv/versions/3.4.10/bin:$PATH
# Official install from a clone outside the project checkout, linked for Claude Code (/shaka).
umask 022
mkdir -p "$HOME/.local/share/shaka"
if [ ! -d "$HOME/.local/share/shaka/source" ]; then
  git clone -q https://github.com/shakacode/shaka.git "$HOME/.local/share/shaka/source"
fi
"$HOME/.local/share/shaka/source/bin/install" --agent claude
```

The script installs Shaka from its own clone, separate from your project, so
the branch you are changing cannot change the Shaka that checks it.

Building Ruby takes a few minutes. Claude Code's
[environment caching](https://code.claude.com/docs/en/cloud-environments#environment-caching)
works like this: when the script finishes within about five minutes, it saves
the container and starts later sessions from that copy without running the
script again; a slower script is not saved, so every new session waits for it.
Claude Code reruns the script when you edit it, when you change the
environment's allowed network hosts, and when the saved copy expires after about
a week. A session that is already running keeps what it has, so start a new
session to use an edited script.

A cached session therefore runs the Shaka its copy was saved with. The
installer tries to turn on Shaka's
[update reminder](keep-shaka-up-to-date.md#get-a-reminder-when-a-claude-code-chat-starts),
which tells you in a new chat when Shaka needs a check or an update. An update
made in a session lasts only for that session, because the next one starts from
the saved copy again. Editing the setup script makes Claude Code run it again;
the script clones the latest Shaka only when no clone is there yet.

Shaka runs on the Ruby that installed it, but the session's own shell still
starts on Ruby 3.3. If your project's commands need Ruby 3.4 too, review the
branch's Gemfile, its gemspec, and any file they load first. `bundle install`
runs them as Ruby with the session's credentials and GitHub access, so do not
run it on a branch you have not reviewed, such as one from a fork. Then ask
Claude in the session:

```text
Run this project's Ruby commands with /opt/rbenv/versions/3.4.10/bin first on PATH. Stop if ruby -v does not report 3.4, otherwise run bundle install
```

Claude sets `PATH` on each command, so shells it does not start that way keep
Ruby 3.3.

A cloud session can open a Shaka PR but cannot yet finish one. Claude Code blocks GitHub's
GraphQL API there, and Shaka uses it to run the final checkpoint and merge. Shaka's doctor
reports a
failed **GitHub GraphQL** check. See [reviewers in the cloud](#reviewers-in-the-cloud)
for what still works. Make the change in the cloud session and let it open the PR,
then stop that chat and finish the PR in a local session, which takes it over as
[resuming unfinished work](working-with-shaka.md#resume-unfinished-work) describes.
Validation and review results stay in the cloud container, so the local session runs
them again on the PR's head:

```text
/shaka https://github.com/OWNER/REPO/pull/NUMBER I stopped the cloud chat that opened it; take it over
```

If the cloud session stopped after making the change but before opening the PR, ask it
to push the branch, stop it, and ask the local session to continue that branch:

```text
/shaka Continue the pushed branch BRANCH and open its PR
```

If it stopped before creating a branch, start the task again in a local session.

## Cursor cloud agents

A Cursor cloud VM does not ship Ruby or rbenv, so the Claude Code script above
does not run there. Ask the agent:

```text
Install Ruby 3.4 with mise, then install Shaka for Cursor from the current main branch
```

To add the script yourself, put this in the environment setup:

```bash
#!/bin/bash
set -euo pipefail
curl -fsSL https://mise.run | sh
export PATH="$HOME/.local/bin:$PATH"
mise install ruby@3.4
export PATH="$(mise where ruby@3.4)/bin:$PATH"
umask 022
mkdir -p "$HOME/.local/share/shaka"
if [ ! -d "$HOME/.local/share/shaka/source/.git" ]; then
  git clone -q https://github.com/shakacode/shaka.git "$HOME/.local/share/shaka/source"
fi
"$HOME/.local/share/shaka/source/bin/install" --agent cursor
```

The clone is created only when that directory is missing. A saved environment
keeps that revision until you edit the script, the same limit as
[Claude Code on the web](#claude-code-on-the-web). The skill is linked for
Cursor at `~/.cursor/skills/shaka`. Start a new chat and look for **Shaka**.

Cursor signs in to GitHub as an app. After this install, continue with
[Agents that sign in as a GitHub App](#agents-that-sign-in-as-a-github-app).

## Agents that sign in as a GitHub App

Some cloud agents, such as Cursor's, reach GitHub with their app's installation
token instead of your account. Every run of that app posts as the same bot
account, such as `cursor[bot]`, so Shaka cannot tell its own comments from
another run's. A Shaka command that needs to find its own comments stops with
an error that explains this, naming the bot when GitHub reports it. `description`
and `walkthrough` look up those comments before they write, so neither is
published from the cloud session. The checkpoint and handoff stop the same way.
[Issue #971](https://github.com/shakacode/shaka/issues/971) tracks support for
app tokens.

Make and validate the change in the cloud agent and push the branch. If
`pr open` stops, look for a pull request on that branch before opening another;
a lost answer can still have created it. When none exists, open the PR from a
local session signed in as you, then publish the description, walkthrough, and
checkpoint there.

GitHub does not report what an installation token may write. For a repository
on github.com, when GitHub GraphQL answers and the token reads
`installation/repositories`, doctor shows **Repository access** as degraded
rather than healthy.

## Reviewers in the cloud

Local review requires a reviewer the cloud environment can run. If none is
available, resume the PR in a local session. Cloud machines may lack the
local reviewer CLI, its sign-in, or Ruby 3.4. If GitHub GraphQL is blocked, Doctor, the repository check, PR status, and opening the PR can fall back to REST.
A review decision, merge queue state, or issue link in GitHub's Development
sidebar may be unknown. Where GitHub's Markdown preview is blocked too, publishing a local
review checks each comment after GitHub stores it and takes back one that renders wrong,
including a reviewer report that shows `\n` outside code; publish that review locally.
The comment is public, and GitHub sends its notifications, until it is taken back. If the
comment was already published unchanged, or taking it back fails, the error names the live comment.
A PR description is checked the same way; an edit made just before a restore can be lost. Its length limit is checked before writing, but its other prose limits go unchecked when it holds text Shaka did not write.
Labeling a ready PR for your merge approval also reads over REST. The label's result names the
fields it could not read, such as the review decision and merge queue state; GitHub still
enforces both when you click merge. Over REST, a required check that a rule ties to one app
matches any check with that name.

Before publishing a walkthrough someone asked for, Shaka records the request as a PR comment,
and that comment cannot be posted from the cloud yet, so ask for walkthroughs from a local
session for now ([#1085](https://github.com/shakacode/shaka/issues/1085) tracks it). When the
walkthrough command runs in a cloud session signed in as you, it creates the walkthrough as a
pending review, which only you can see. Shaka checks how GitHub stores it, reads the PR's commit once more, then
submits it. If a check fails or the PR has moved to a newer commit by that last read, Shaka
deletes the pending review and nothing is published; if GitHub refuses the deletion, the error
names the review for you to delete on the PR. A check that fails after submission leaves the
walkthrough published, so look at the PR before asking for another. Earlier walkthroughs are
not collapsed and their notes stay, so Shaka refuses new notes there rather than post a second
set beside them.

Other PR actions still need GraphQL.

The opt-in [DeepSeek reviewer](settings.md#reviewlocal_review_agents) runs through
Shaka's Ruby OpenRouter API adapter. It does not require native DeepSeek support in
Codex, Claude Code or Cursor, and does not change the coding host's model.
To use it, set `OPENROUTER_API_KEY` as an environment variable in the cloud environment
running Shaka, and either add DeepSeek to the repository's reviewer list or list it on the
machine as shown below.
It needs Ruby and outbound HTTPS to `openrouter.ai`.

In Claude Code on the web, add the key under the environment's **Environment variables**,
not as a [network secret](https://code.claude.com/docs/en/cloud-environments#add-network-secrets),
then start a new session; a running session keeps the variables it started with.
A network secret stays outside the session's machine, so Shaka cannot read it and the
review reports a missing key. Anyone who can use the environment can read its variables,
so keep the key out of an environment other people share. A new environment's
**Limited** network access does not allow `openrouter.ai`: add it under **Allowed domains**,
or choose **Full** [network access](https://code.claude.com/docs/en/cloud-environments#network-access).

A cloud machine starts fresh, so it has no
[machine reviewer list](settings.md#choose-reviewers-for-your-machine) unless the setup
script writes one. List the reviewers the environment can run, and each becomes a fallback
in a repository where no reviewer entry matches it, unless that repository's `provider_coverage`
leaves out its provider ([fallback rules](settings.md#choose-reviewers-for-your-machine)).
For example, to give repositories the DeepSeek reviewer above without adding it to their
reviewer lists, set the key and add this to the setup script:

```bash
mkdir -p "$HOME/.agents/shaka"
cat > "$HOME/.agents/shaka/local-reviewers.yml" <<'YAML'
version: 1
reviewers:
  - cli: openrouter
    model: deepseek/deepseek-v4.1-flash
YAML
```

Try one review in the target environment before relying on it. A
[recorded Claude Code web trial](https://github.com/shakacode/shaka/issues/277#issuecomment-6541487155)
describes API, runtime and reviewer limits for that session.
