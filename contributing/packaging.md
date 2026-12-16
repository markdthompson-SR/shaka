# Build and test the pilot gem

The gem packages the same skills, workflow configuration, installer, and Ruby helpers
as the source checkout. The `shaka` skill is a small trust bootstrap: `shaka workflow`
strictly validates and renders its packaged `skills/shaka/config/workflow.yml` before
an agent follows the procedure.
It adds no runtime gems and does not install a global agent profile. The source
prepares `1.0.0`; publication requires the checks and explicit approval in the
[release process](releasing.md). Gem versions before `1.0.0` lack the current
workflow. Registry publication alone establishes neither
real-use acceptance nor broader host compatibility.

Build from the trusted source directory; RubyGems reads package files relative
to the working directory. With the source installation from the first-use guide:

```bash
cd "$HOME/agent-tools/shaka"
gem build shaka.gemspec
```

To try the built package without changing your application bundle or normal gem
installation, use a separate gem home. These environment values apply only to the
individual commands:

```bash
shaka_gem_home=$(mktemp -d)
GEM_HOME="$shaka_gem_home" GEM_PATH="$shaka_gem_home" gem install --local --no-document ./shaka-1.0.0.gem
GEM_HOME="$shaka_gem_home" GEM_PATH="$shaka_gem_home" "$shaka_gem_home/bin/shaka" --help
GEM_HOME="$shaka_gem_home" GEM_PATH="$shaka_gem_home" "$shaka_gem_home/bin/shaka" workflow
```

Keep this temporary home for packaging checks only. A real pilot installation must
keep its trusted source outside the agent's writable directories, including any
temporary directories the host allows. Do not export the test gem environment into
your application's shell or add the pilot to its Gemfile.

## Validate a consumer seam in CI

Use the [pinned validation commands](../README.gem.md#validate-team-configuration)
from the gem README. Gem versions before `1.0.0` lack this check. Keep an
existing pinned source checkout until you can pin a published `1.0.0` or later.

That command uses the same `RepositoryConfig` implementation as the installed skill.
A passing payload includes `"mode": "local/candidate"` with `grants_policy` and
`grants_merge_authority` both `false`. Treat it as structure evidence: unknown keys,
duplicate keys, YAML merge keys (`<<`), keys tagged other than `!!str`, invalid nested
values, unsafe paths, missing scripts, and
non-executable scripts fail with a non-zero exit. It is not trusted policy and cannot
authorize a merge. Agents still load merge and review policy with
`shaka seam check --ref SHA` against an immutable default-branch commit.

Omitting both `--local` and `--ref` keeps the historical candidate check and prints the
same no-authority diagnostic on stderr. Prefer `--local` in CI so the mode is explicit.
Once a `--local` release is published, delete consumer-owned Shaka schema clones such as
a `shaka_contract?` helper or a copied seam-contract test.

Applications that only need the experimental public-comment screen can load
`shaka/public_comments` from this package without the skill; see
[screen public comments from Ruby](public-comments-api.md).

The package also contains `shaka-install`, which runs `bin/install`. It installs the
official checkout, cloning it into `~/.local/share/shaka/source` unless `--directory DIR`
names another place, and links the selected hosts to it. From gem `1.0.0`,
new installations select the tag matching the gem version. Existing registered
installations keep their source selection. An explicit repository or branch
overrides the default. The
[first-use guide](../docs/getting-started.md) explains the trusted source and host startup
boundaries.

## Code scanning

This repository's CodeQL workflow scans Ruby on pull requests and pushes to
`main`. Public GitHub.com repositories can run it without a paid Advanced Security
license. A private fork needs GitHub Advanced Security or equivalent code scanning
enabled before the workflow can upload alerts; GitHub Actions and code scanning
must also be allowed in the repository settings.

## Upgrade, rollback, and removal

RubyGems installs each version in its own directory. A manually installed skill
link keeps pointing to its original version. To change that link, inspect its
destination, remove only the known pilot symlinks, then run the new version's
installer. Do not remove a foreign directory or silently repoint another skill.
You can retain the prior gem version and relink it for rollback.

Remove the pilot `shaka`, `mct`, `rct`, `mct-claude`, `rct-claude`, `mct-antigravity`, `rct-antigravity`, `mct-t3`, and `rct-t3` skill links before uninstalling the
version they point to. For the
isolated packaging check above:

```bash
GEM_HOME="$shaka_gem_home" GEM_PATH="$shaka_gem_home" gem uninstall shaka --all --executables
```

A two-version artifact trial also confirmed explicit upgrade and rollback while
preserving an existing skill link. The package test builds and installs the actual gem into a temporary home, runs
the installed helper and installer from outside the source checkout, then removes
the package. Existing installer tests cover repeat installation, collisions, and
source updates. These checks validate the artifact; they do not establish host
compatibility or authorize a registry release.

The package is distributed under the
[MIT license](../LICENSE). The gem includes the license and declares it in its metadata.
Future registry publication still requires separate maintainer approval and follows
the [release process](releasing.md). Packaging uses
[standard RubyGems tooling](https://guides.rubygems.org/make-your-own-gem/).
