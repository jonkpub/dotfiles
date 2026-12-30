# Anomaly workstation dotfiles

A small, public, provider-neutral configuration core for one macOS workstation
and one Omarchy Linux workstation. It establishes the shared floor that native
agents and ordinary shells can rely on without trying to turn every AI product,
cloud service, desktop preference, or private credential into dotfiles.

## Development environment profiles

See [the environment guide](environments/README.md) for separate desktop, headless VM and agent setup targets, with `.agent` as the provider-neutral cloud environment contract. The workstation bootstrap below remains unchanged.

## Start on a fresh machine

Run this from your normal account with Bash and curl. The command uses the
version on GitHub's main branch. To run a checkout you already have, use
`bash bootstrap.sh --local` from its root instead.

```sh
bash -c "$(curl -fsSL https://raw.githubusercontent.com/jonkpub/dotfiles/main/bootstrap.sh)"
```

The [installer](bootstrap.sh) clones into `~/dotfiles`, installs prerequisites,
builds the Blood service and opens **Dotfiles Integrations** in Switchblade. It preserves existing
regular files and leaves all optional tools unselected. Select a tool and
confirm the specific setting to apply. Reopen the picker with
`~/.local/bin/workspace integrations`. No provider account is required.

For [Omarchy on a Mac](docs/omarchy-mac.md), run setup from inside Linux.
ARM64 Omarchy starts with the Blood CLI and systemd service.
[Build the latest Switchblade launcher and plugin](docs/omarchy-mac.md#build-switchblade-on-arm64-linux)
inside Linux, or reuse the verified ARM64 build.

Prebuilt upstream launcher targets are x86-64 desktop Linux with apt, pacman or dnf and
Apple Silicon macOS 26+. Linux needs a recent glibc, user namespaces and
nested mounts for Casket. See [setup details](docs/dev-stack.md#first-run)
for package manager permissions and the terminal fallback.

## Set up a workspace manually

Start in the checkout with Zsh, Git, sqlite3, Perl, curl and the
[build prerequisites](docs/dev-stack.md#build). Switchblade setup and
launch require Python 3. No AI provider or account is required.
Preview first, then apply the same setup.

```sh
bin/workspace setup
bin/workspace setup --apply
```

This builds the Blood service and Switchblade plugin,
links missing profile files, adds `~/.local/bin/workspace`, enrolls this checkout,
syncs public upstreams and refreshes the private system map. Existing regular
files stay in place. Conflicting symlinks stop setup. Add `--daily` to both
commands for scheduled sync. Use `--no-sync` to skip enrollment and upstream sync.

| Command | What it does |
| --- | --- |
| `workspace dashboard` | Open [System](docs/dev-stack.md#dashboard-and-widgets) for health, Toolbelt and sync |
| `workspace updates` | Read open findings in the terminal |
| `workspace sync` | Refresh the upstreams and local map |
| `workspace configs` | List file names and link status |
| `workspace edit git` | Edit the repo's portable Git settings |
| `workspace integrations` | Choose tools and settings |
| `workspace files` | Browse, sort, preview and manage files, favorites and recoverable moves |
| `workspace screenshots` | Search screenshots in folders you have indexed |
| `workspace search status` | Check opt-in filename, text, PDF and image indexing |
| `workspace processes` | Inspect CPU, resident memory and repeated process names |
| `workspace startup` | Review user jobs and manage the daily sync |
| `workspace maintenance` | Check cache sizes, refresh the map and inspect sync health |
| `workspace workspaces` | View the active desktop, switch workspaces or focus a window |
| `workspace awake -- COMMAND` | Prevent sleep for one local command |
| `workspace power` | Set timers, schedule sleep prevention and manage triggers |
| `workspace health` | Inspect resource use, dependencies and feature rollback |
| `workspace dictation` | Start, finish or cancel a Hex dictation |
| `workspace branches OWNER/REPO` | Preview a missing GitHub `dev` branch without changing existing branches |
| `workspace storage plan` | Read-only [thin checkout and cache layout](docs/storage-layout.md) preview |
| `workspace cache gc --plan` | Report managed cache usage; no deletion in stage one |
| `workspace apps` | Preview optional [desktop tools](docs/dev-stack.md#desktop-tools) |
| `workspace apps --only transfuse` | Preview [optional Transfuse HTTP fixture client](docs/dev-stack.md#transfuse-http-fixtures); explicit eligible-license opt-in |
| `workspace apps --only bleed` | Preview [optional local Bleed source builds](docs/bleed.md); no hosted pairing or auto MCP |

### Repository branch policy

The shared [agent context](AGENTS.md#repository-branches) treats the existing
default (usually `main` or `master`) as stable, with `dev` for integration and focused
feature PRs. Stable remains the release branch. Existing branches and open PRs
are not rewritten.

For an existing personally owned GitHub repository, authenticate `gh` as its
owner and name the exact target:

```sh
workspace branches OWNER/REPO
workspace branches OWNER/REPO --apply --expect SHA_FROM_PREVIEW
```

The command requires Python 3 and GitHub CLI only when invoked. It is a dry run
by default, creates only a missing remote `dev` ref at the existing stable
commit, and refuses non-owned repos, forks, archived repos, an occupied
`dev/` namespace and empty repositories. For an existing nonstandard default
branch, preview with `--base EXACT_DEFAULT`; creation requires the identical
base and the SHA from preview:

```sh
workspace branches OWNER/REPO --base EXACT_DEFAULT
workspace branches OWNER/REPO --base EXACT_DEFAULT --apply --expect SHA_FROM_PREVIEW
```

A repository with an existing `dev` is already compliant with the branch-presence
policy, including those with a nonstandard default; it is never modified.
It never uploads local files, changes the default branch, or updates an
existing `dev`. For a new repository, use the helper after the first stable
commit has been authorized and published. Setup and provider installation do
not run this command. Use the full SHA printed in the preview to pin creation;
`--expect` is optional only for `main` or `master`.

See [desktop panels](docs/dev-stack.md#desktop-panels) for platform support and read-only terminal views.

Use `bin/workspace` directly until `~/.local/bin` is on PATH. Config opens the
repository source in your editor. **Linked** files use it immediately.
**Local** means a separate file still controls that setting on this machine.

The desired permanent home is a standalone public repository:

```text
GitHub: jonkpub/dotfiles
└── public portable core
    ├── provider-neutral AGENTS.md
    ├── generated private system map
    ├── macOS, Linux, and Omarchy profiles
    ├── shell, Git, tmux, and terminal-tool configuration
    ├── organization policy and safe bootstrap
    └── Linux verification
```

`~/dotfiles` will be a direct checkout of that repository. There is no rsync
mirror, profile-repository subtree, router installation or shared credential store. The local Blood service powers Switchblade.

## What this manages

- a concise global [`AGENTS.md`](AGENTS.md) that tells compatible native agents
  to read a locally generated system map first;
- a native-agent compatibility registry and a minimal adapter generator for
  tools that require a different instruction-file name;
- safe links for the selected shell profile, Git, tmux, Starship, Atuin, and
  broot configuration;
- an advisory organization policy for projects, personal files, inboxes, and
  the deliberate iCloud `Agent Exchange` boundary;
- package *references* for macOS, generic Linux, and Omarchy;
- a default-deny bootstrap and regression tests.

It intentionally does **not** manage:

- model-provider configuration, API keys, raw credentials, private keys,
  personal accounts, or a secrets broker;
- Tailnet ACLs, exit nodes, cloud servers, SSH setup, or remote login;
- an Omarchy desktop, Hyprland configuration, theme, monitor layout, or
  keybindings;
- automatic file reorganization, desktop daemons, provider routing, or any
  always-on agent service.

Those are future, separately scoped projects. A later private capability
broker can use the same context and policy vocabulary without being embedded
in this public repository.

## Profiles

| Profile | Shell behavior | Package reference | Platform boundary |
| --- | --- | --- | --- |
| `darwin` | Shared Zsh entrypoints | [`profiles/darwin/Brewfile`](profiles/darwin/Brewfile) | Personal applications and machine paths stay local. |
| `linux` | Shared Zsh entrypoints | [`profiles/linux/packages.txt`](profiles/linux/packages.txt) | Generic Linux only; distribution installation stays explicit. |
| `omarchy` | Managed Bash workflow fragment; existing Omarchy Bash entrypoint remains user-owned | [`profiles/omarchy/packages.txt`](profiles/omarchy/packages.txt) | Omarchy-owned `/usr/share/omarchy` and desktop configuration remain untouched, including stock Starship. |

The installer detects the current platform and refuses a forced profile that
does not match it. Omarchy remains Bash-first by default; this repo never
changes the login shell or writes `~/.bashrc`. On Omarchy it installs the
shared fragment at `~/.local/share/dotfiles/bash/workflow.bash` and leaves the
existing Omarchy Bash entrypoint byte-for-byte untouched. An agent may propose
one reversible include in that user-owned file only after presenting the
specific diff; the core installer never performs that migration.

## Bootstrap model

The [Blood planner](core/main.blood) selects the profile, builds the link
manifest, validates project names, chooses exchange roots, evaluates agent
readiness and [renders the System Map](core/map.blood). The Zsh commands
collect host observations and perform filesystem operations, Git checks,
Finder requests and rollback. Shell, Git, tmux and application configuration
stay in their native formats.

### Build before first use

Each checkout needs a native planner. On Linux use Clang 16+, Git, Zsh,
curl, tar and shasum. On Apple Silicon use macOS 15+ and Xcode Command Line
Tools. Blood 0.0.26 has no pinned Intel macOS release here.

```sh
cd ~/dotfiles
bin/build-core --fetch
bin/install-core
```

The explicit fetch downloads a temporary compiler, checks it against
[the release hashes](core/SHA256SUMS), runs Blood checks and tests, and
builds `.build/workstation`. Run `bin/build-core` without the flag when
Blood 0.0.26 is already on PATH. Rebuild after changing the Blood sources.
Normal use of the five workstation commands needs no compiler or network.
The installer defaults to an installation preview. The map refresher
defaults to writing the private map.

### Development tools

Run `bin/dev-stack doctor --json`. The Blood planner checks duplicate and unsafe
targets and desktop ownership. Missing optional tools are informational.
Run `zsh tests/native-test.zsh` for offline Git and SQLite checks.

On Linux amd64, `bin/pack-core` uses Blood 0.0.26, Clang, static libc and
[bpack](https://github.com/anomalyco/bpack/tree/1b916d47e8befbac98a46b037a7fa7971597f119)
on PATH. Build that bpack revision separately with Blood 0.0.19 and its
upstream build.sh. The command compares all three static and native link
plans and writes `.build/workstation.tar`. The only image payload is the
planner. For example, its arguments `links linux` print a relative manifest.
The host installer stays outside the image.

### Apply the preview

After reviewing the exact plan, apply it explicitly:

```sh
~/dotfiles/bin/install-core --apply
```

`install-core` refuses to replace ordinary files, directories, or foreign
symlinks. It also creates the private local system map atomically at:

```text
~/.local/share/workstation/SYSTEM_MAP.md
```

That map is deliberately not tracked. It gives agents session-fresh, concise
context: machine profile, project placement policy, safe helper inventory,
publication state, and core rules. It contains no credential values, host
inventory, raw Tailnet state, or personal account data.

The public policy sources live in `config/workstation/`: principles, Git
workflow, project lifecycle, machine roles, organization policy, and safety.
The generated map names these files so an agent can load only the relevant
document for its current task.

## Native-agent compatibility

The public [native-agent integration registry](config/workstation/agent-integrations.md)
keeps `AGENTS.md` as the sole source of shared policy. It records which tools
discover that file directly and which tools need a tiny local import adapter.
The local scanner/generator is for agents, recovery, CI, and the optional Agent
Console; a person does not need to memorize it:

```sh
~/dotfiles/bin/agent-context --check
~/dotfiles/bin/agent-context --apply
```

`--apply` creates only missing managed adapters. It never overwrites an
existing unmarked Gemini context file. If a deliberate merge is
approved, `--apply --merge-existing` first writes a private timestamped backup
under `~/.local/state/workstation/agent-adapters/backups/`, then appends a
two-line import of `~/AGENTS.md`. The adapters contain no policy copy, secrets,
model settings, or credentials.

If a managed map needs a refresh:

```sh
~/dotfiles/bin/refresh-system-map --apply
```

## Agent-owned project roots

Agents can create new work through the dry-run-first helper without moving or
classifying existing user content:

```sh
~/dotfiles/bin/new-agent-project --kind scratch --name browser-experiment
~/dotfiles/bin/new-agent-project --kind project --area labs --name agent-console --apply
```

Scratch work is placed under `~/Projects/_scratch/YYYY-MM-topic`. Durable
projects are placed under `~/Projects/<area>/<project>` and initialized as new
Git repositories. Existing targets are always refused.

## Switchblade and the headless monitor

On Apple Silicon macOS and x64 Linux, including Omarchy, setup installs
[Switchblade](https://anoma.ly/switchblade/) if missing, pairs the local
plugin and starts a Blood user service. Use `--no-switchblade` for a
terminal-only setup. Neither setup mode changes desktop shortcuts.
For a checkout with the core and dependencies already built, use

```sh
workspace switchblade             # build and validate a temporary preview
workspace switchblade --apply     # pair and start the service
workspace switchblade --start     # start hidden, with an empty native file index
workspace switchblade --show      # show the verified launcher
workspace service --status        # local health and finding count
workspace dashboard               # open System
workspace dashboard --tab review  # manage to-dos and findings
workspace updates --detail        # terminal fallback
```

Build the [latest stable launcher and matching extension](docs/dev-stack.md#managed-launcher)
together. Quit an existing launcher after saving your work. Starting the
app directly can index your home directory. Use the commands above for
launch and login shortcuts. The Files panel searches only the locations
you enroll in Blood unless you explicitly request a wider walk.

New pairings start with **Apps · Review · System** if there is no saved
widget layout. Open Apps to find a system application. Use Review to
add a local to-do or resolve, defer or dismiss a finding. In System,
check health, Toolbelt versions, configuration links and upstream sync.
Use [Widgets or a reversible preview](docs/dev-stack.md#dashboard-and-widgets)
to change a saved layout. Press Tab from an empty search to open chat.

Type a filename to see [approved matches and previews](docs/dev-stack.md#filename-previews).
Open **Dotfiles Files** for a split view. A filename-only grant shows
metadata; **Preview text** reads an eligible file once. Content indexing
requires separate approval. Daily upstream fetches remain optional through
`bin/schedule-stack --apply`.

The [Blood service](core/service.blood) runs under launchd or systemd
as your user. It binds to `127.0.0.1:47651`. Each installation pairs a
private module with a local key under `~/.local/share/workstation/service`.
Keep the installed module and key private. Only the unpaired template is
portable. Stop and unregister the service with `workspace service --remove`.
Remove the plugin separately in Switchblade with `switchblade ext remove dotfiles`.
These operations preserve the monitor database and daily schedule.

See [the development guide](docs/dev-stack.md) for build prerequisites,
Linux desktop setup, the review workflow and rollback.

## Development roadmap

The [Anomaly upstream maintenance plan](docs/upstream-maintenance.md) breaks
cross-project change detection into agent tasks with offline acceptance tests.

## Local extensions

Keep deliberate machine-specific preferences outside the public core:

- Zsh: `~/.config/dotfiles/local/zsh.zsh`
- Omarchy Bash: `~/.config/dotfiles/local/bash.sh`
- Git identity, signing, and credential-related settings:
  `~/.config/dotfiles/local/gitconfig`
- macOS package/application choices: a local, untracked Brewfile
- Omarchy desktop configuration: its documented user-owned files under
  `~/.config`, managed with Omarchy’s own setup tools

The shell entrypoints load these files only when present. They are optional;
they are not created, published, or assumed by this repository.

On a fresh machine, the bootstrap creates a writable local `~/.gitconfig`
wrapper that includes the public portable fragment and the optional local Git
file above. Normal `git config --global` writes therefore stay local and can
never write through a symlink into this public repository. If `~/.gitconfig`
already exists, the installer preserves it and still installs the portable
fragment; an agent must show a reversible include-only migration before
enabling that fragment for the existing global configuration.

## Organization policy

The policy in [`config/workstation/organization.md`](config/workstation/organization.md)
is deliberately flexible:

- canonical development work lives under `~/Projects/<area>/<project>`;
- disposable agent experiments start under `~/Projects/_scratch/YYYY-MM-topic`;
- durable personal material lives under `~/Documents/<area>` or the platform
  media library;
- Desktop and Downloads are inboxes, not long-term authority;
- iCloud is personal/archive storage; `Agent Exchange` is the intentional
  cross-boundary hand-off point;
- agents may classify and propose moves, but durable moves require a preview,
  reference and Git check, recovery path, and approval.

This is a clean forward model, not a bulk migration command. Existing Mac
content is classified before it is moved, and the policy can evolve without
breaking repositories because project roots, Git remotes, and references are
checked first.

## Verification and publication

Run the portable bootstrap regression suite locally:

```sh
export TMPDIR="${TMPDIR:-/tmp}"
zsh ~/dotfiles/tests/install-core-test.zsh
zsh ~/dotfiles/tests/new-agent-project-test.zsh
zsh ~/dotfiles/tests/agent-context-test.zsh
```

The repository includes a Linux CI workflow for the same test. It becomes
active only after the standalone GitHub repository exists.

Before the first public push, perform and record:

1. tracked-file secret scan;
2. machine-specific identifier and path audit;
3. clean intended Git status review;
4. proposed public-file manifest review;
5. bootstrap test and CI review;
6. only then GitHub repository creation, direct `origin`, and first push.

The old mirror-based dotfiles workflow is intentionally absent from this
portable core. It remains intact in the existing local worktree until the
public projection has passed that pre-publication review and the user approves
the switch.
