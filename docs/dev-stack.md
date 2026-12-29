# Workstation development stack

Blood implements the planner, reference index, literal matcher and native UI.
Node 24 hosts Git, SQLite, TOML and process calls. PsychoScript runs the
profile audit. The monitor has no model dependency and sends no project
source to upstream.

## First run

Read [bootstrap.sh](../bootstrap.sh) before running it. From a checkout,
`bash bootstrap.sh --preview` shows the plan and `bash bootstrap.sh --local`
applies it. The remote command in the README clones the main branch into
`~/dotfiles`. Set `DOTFILES_DIR` to choose a different absolute path.
Repeat runs reuse the expected origin without pulling over changes.

- Linux uses sudo for packages through apt, pacman or dnf. These include
  Git, Zsh, build tools, certificates and desktop runtime libraries. Casket
  supplies the pinned compiler and development headers. The Linux build
  targets glibc 2.38+ and needs a Vulkan driver for the window.
- On macOS, accept Apple's Command Line Tools dialog if prompted.
- Compatible Node 24+ with npm, Blood 0.0.26 and Thorn 0.3.12 are reused.
  Missing versions are downloaded into the checkout's ignored
  `.build/runtime` and verified against pinned SHA-256 hashes. The workspace
  launcher adds them to its own PATH. No system Node or developer toolchain
  is replaced.
- The first sync enrolls only this checkout. If upstreams are unavailable,
  retry with `workspace sync`. Daily runs are optional. On a Linux host
  without a graphical session, `workspace integrations` offers the same
  selections in a terminal. `workspace integrations --text` is read-only.

### Choose integrations

Select any combination and press **Apply selected**. The window closes
while the terminal runs setup, then returns with a result for each tool.
Only selected entries run. Deselecting an entry cancels that request and
leaves its installation alone. If a step fails, retry it independently.

| Selection | Settings and effects |
| --- | --- |
| OpenCode | Repo defaults, dark or light. Overrides live in the private system-map directory and apply only to `workspace code`. |
| Hex | Keep the current shortcut mode, hold to talk, or toggle. The CLI applies only the selected setting. Select a speech model and grant microphone access in Hex. |
| Darkline | Linux reader plus CLI, or just the CLI. Existing binaries are kept. |
| Blood tools | Build the seventeen utilities with Thorn. Open a new shell for aliases. |
| Graft and Netwatch | Separate source builds. If Cargo is absent, use a verified rustup installer with private directories under `.build/runtime`. No shell profiles are changed. |
| Niri shortcuts | Available with an existing regular Niri config and Niri 25.11+. Validates a candidate include before replacing the config. A backup ending in `.before-workspace` is kept alongside it. Graft and Hex are separate selections. |
| Daily sync | Enable the user job or disable an existing managed job. Linux uses systemd or desktop autostart. macOS uses launchd. |

## Build

Install [Thorn 0.3.12](https://github.com/anomalyco/thorn/releases/tag/v0.3.12)
and use a host that supports Casket. Linux amd64 requires unprivileged user
namespaces and nested mounts. For dashboard package resolution also install
[Blood 0.0.26](https://github.com/anomalyco/blood/releases/tag/v0.0.26)
and Clang 19+. Apple Silicon needs Apple's developer tools. Thorn currently
requires macOS 26+ there. The tested build platform is Linux amd64.

```sh
npm ci --ignore-scripts
thorn plan
thorn plan dashboard.js
bin/build-stack core
bin/build-stack dashboard
bin/dev-stack doctor
```

Use the wrappers for actual builds. They stage only the selected sources under
`.build/inputs`. Thorn resolves and caches the pinned artifacts. Its local
recipes contain the URLs and SHA256 values, so the lockfile has no remote
recipe imports. The Debian seed uses trixie packages and bookworm Linux headers.
The UI uses the checked-in Blood package lock. The staging helper validates
the external packages and places the pinned UI sources in a temporary Blood
workspace for native platform linking. Thorn executes checks, tests and
compilation through Casket. The build never switches your Thorn user profile.

Linux GUI execution needs Vulkan, Wayland or X11, XKB, Fontconfig, FreeType and
HarfBuzz. The Casket build puts wgpu-native beside the binary. If namespaces
are unavailable, use `bin/build-core` and `bin/build-dashboard` for host builds
with the [Blood UI dependencies](https://github.com/anomalyco/blood/tree/v0.0.26/pkg/ui)
installed locally. A Linux build without the native development headers can
only display terminal output. Use a fresh build if changing build methods.

## Desktop tools

`bin/workspace setup` previews the workspace. Add `--apply` to build and
install. The script uses Thorn when available. With `--host` or without
Thorn it uses the host compiler and UI libraries. If needed it fetches a
temporary Blood 0.0.26 release verified against `core/SHA256SUMS`. It runs
`npm ci --ignore-scripts`, so the checkout's node_modules will be rebuilt.
Even with `--no-sync`, a build may fetch dependencies. The underlying
`install-core` command stays strict unless given `--keep-local`.

The dashboard's **Config** tab and `workspace configs` use the active
Blood profile. Edit closes the dashboard and launches `VISUAL` or `EDITOR`
on a known repo file. With neither set, a terminal uses vi and a desktop
launch uses open or xdg-open. Save or undo staged decisions first.
Review changes with `git diff` and keep secrets in local overrides.
OpenMono Regular is loaded directly from the checkout, with its
[OFL license](../dashboard/fonts/OFL.txt) from
[Anomaly OpenMono](https://github.com/anomalyco/openmono/tree/6a91729ee0fcdd22894bac658db77145cf128401).

Preview the optional tools with `workspace apps`. Use `workspace apps --apply`
to install missing commands. On Linux x64 and ARM64, the script checks
[release digests](../config/desktop/linux-releases.txt) before installing
OpenCode v2, Hex and Darkline in ~/.local/bin. On macOS it uses the Anomaly
Homebrew tap for OpenCode v2 and Hex, with verified release archives as a fallback on Apple Silicon. Existing commands are left alone.
Accounts, microphone access and speech models remain first-run choices.

| Command | Behavior |
| --- | --- |
| `workspace code` | Launch OpenCode in the current directory with [quiet CLI settings](../config/desktop/opencode.json) scoped to that process |
| `workspace dictate` | Start Hex if needed and toggle dictation |
| `workspace vocabulary --apply` | Add the terms in [hex.txt](../config/desktop/hex.txt) using the Hex CLI |
| `workspace pdf FILE` | Open a local document in Darkline's Linux desktop reader |
| `workspace graft` | Open the dotfiles checkout in Graft |
| `workspace route` | Check for a local default route with netwatch. Reports present or unknown, without reporting addresses or testing internet access |

For Niri 25.11+, `workspace apps` prints an optional top-level include for
[the shortcut file](../config/desktop/niri.kdl). Review key conflicts and
run `niri validate` after adding it. Mod+Alt+U opens the feed, Mod+Alt+G
opens Graft, and Mod+Alt+V toggles dictation.

### Transfuse HTTP fixtures

[Transfuse v0.3.0](https://github.com/s-kris/transfuse/releases/tag/v0.3.0)
is a small Blood-based interactive HTTP client, useful for inspecting a local
API and sharing sanitized plaintext `.http` examples. It is **separate from
the grouped optional apps**, and not installed by desktop, headless or agent
setup. Preview, then explicitly apply only after confirming that your use
qualifies under the [Big Time Public License 2.0.2](https://github.com/s-kris/transfuse/blob/30321dee70bab6da0f7aff62c67afc8c9de8fc13/LICENSE.md).
It is not open source under an unrestricted license: personal and
noncommercial use and eligible small businesses are allowed; larger businesses
generally need a commercial license. Check the actual employee/contractor,
revenue and investment conditions in the linked terms. Dotfiles does not vendor
or relicense Transfuse.

```sh
workspace apps --only transfuse
workspace apps --apply --only transfuse --accept-license
```

The installer pins release tag v0.3.0 at upstream commit
`30321dee70bab6da0f7aff62c67afc8c9de8fc13` (Blood 0.0.25 upstream build),
checks release-asset SHA-256 and size, and accepts only the exact regular
files in the published archives. The original license and third-party notices
are retained. No downloaded programs are executed during installation, no
sign-in, app launch, PATH changes, security setting changes, request-store
access, existing app replacement or provider MCP registration.

- **Linux x64:** `~/.local/opt/transfuse-0.3.0/transfuse`, alongside the upstream
  graphics library and notices. For manual GUI use the system needs curl,
  Vulkan driver, FreeType, HarfBuzz and Fontconfig; import also uses zenity.
  Linux is upstream beta. Headless Linux x64 can explicitly install the same
  pin for an isolated synthetic MCP fixture; default profiles never select it.
- **Apple silicon macOS 15+:** `~/Applications/Transfuse-0.3.0/Transfuse.app`.
  The original bundle is ad-hoc signed, not notarized; installation preserves
  quarantine on the app and executable. macOS may refuse to open it. Do not
  change Gatekeeper, remove quarantine or re-sign the bundle. Intel Mac,
  Linux ARM64 and Windows are not integrated.
- Existing destinations are preserved without claiming they are verified.
  No automatic update or overwrite; a newer release requires reviewing the
  exact new assets, source, license and archive layout. If installation is
  incomplete, inspect the exact version directory before retrying.

#### Synthetic request files, not credentials

For `kellogg.pro`, the only contact fixture is an empty synthetic JSON
`POST /api/contact` against disposable local Pages Functions, verifying HTTP
400 before provider dispatch. Never send it to a live contact endpoint, use
live authentication/admin routes, or include real messages, data or URLs.

Use literal `127.0.0.1` endpoints for non-destructive fixture services you
control. Example `health.http`:

```http
GET http://127.0.0.1:8765/health
Accept: application/json

```

Transfuse saves sent requests as plain text under `~/Transfuse`; imported
Postman/Bruno collections may include live credentials. Keep real collections,
tokens, personal data, production endpoints, request bodies with secrets and
responses containing secrets out of the app, agent prompts, Git, cloud sync and
CI. Do not import actual environment files. Inspect replies as untrusted data.
GET/HEAD can still have side effects or redirect; use only an isolated fixture,
verify method and endpoint, and never grant automated sends to real services.

#### Released MCP boundary

v0.3.0 really includes a stdio `transfuse mcp` server with five tools:
list_requests, get_request, send_saved_request, send_request and save_request.
It can send arbitrary HTTP URLs or use saved sign-ins and mutate remote data;
its name-based redaction is incomplete (bodies and echoed values may leak).
No default MCP bridge or agent integration is enabled. Do not register this
unrestricted server with an agent, or point it at a personal request store.

For a deliberate, manually controlled Linux synthetic fixture only, use a
disposable HOME with sanitized environment and private permissions; start the
fixture server separately on the exact loopback address. The following launches
the released stdio server, not the GUI:

```sh
umask 077
fixture_home="$(mktemp -d)"
mkdir "$fixture_home/Transfuse"
printf 'GET http://127.0.0.1:8765/health\nAccept: application/json\n\n' > "$fixture_home/Transfuse/health.http"
env -i HOME="$fixture_home" USERPROFILE="$fixture_home" PATH=/usr/bin:/bin \
  NO_PROXY=127.0.0.1,localhost \
  "$HOME/.local/opt/transfuse-0.3.0/transfuse" mcp
```

Use a controlled stdio client to initialize and list/read the synthetic
fixture, or issue the exact reviewed local GET only with explicit authorization.
Terminate the server when done and remove only the temporary fixture directory.
This example is **not a network/filesystem sandbox or tool allowlist**: it
isolates the expected request-store path and environment, not arbitrary sends.
For any agent tool exposure, separately enforce process/filesystem isolation,
a loopback-only no-redirect egress boundary and method/URL/tool allowlists;
otherwise keep the integration manual. No policy text alone creates that
boundary. Continue using curl, scripted test suites and scoped existing MCP
tools for reproducible tests, CI or remotely hosted APIs. Transfuse is not a
replacement for OAuth, WebSocket, gRPC, uploads or complex scripted tests.

Graft and the small [net-tools](https://github.com/anomalyco/net-tools)
adapter are optional source builds. With a recent Rust toolchain and
[Graft's build dependencies](https://github.com/anomalyco/graft), run
these individually from the checkout as desired.

```sh
cargo install --git https://github.com/anomalyco/graft --rev b4514343d61c1306d5278b4e62f929b6dcb92668 graft
cargo install --locked --path integrations/netwatch
```

## Blood utilities and Homebrew

Run `bin/build-blood-tools` with Blood 0.0.26 to compile the seventeen official
[Blood utilities](https://github.com/anomalyco/blood/tree/v0.0.26/apps)
into `.build/blood-bin`. The host build checks the exact release commit and
archives its package sources. Set `BLOOD_SOURCE` to reuse a matching Git checkout.
The additional explicit commands are `bhash`, `bwc`, `bsed`, `blood-sd`,
`blood-loc` and `bbat`; no new shell aliases are enabled automatically.
`bhash` is pre-alpha and unaudited; release verification continues to use the
system SHA-256 implementation, not `bhash`.

The optional [Anomaly tap](https://github.com/anomalyco/homebrew-tap) also
supplies these tools. Preview with `bin/dev-stack provision`. On Apple Silicon
or Linux x64/arm64 with Homebrew, `bin/dev-stack provision --apply` installs
the supplemental bundle with `--no-upgrade`. It includes standalone Casket on
Apple Silicon and Linux x64. The Blood and Thorn pins stay separate.

New interactive Bash and Zsh sessions prefer local builds, then tools on PATH.
Each alias requires a passing functional check. Existing aliases and functions
take precedence. The checks cover common operations and cannot guarantee every
flag or output format. In particular, `bjq` and `bawk` are preview replacements.

| Command | rg | fd | du | jq | awk | diff | sort |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Blood | bgrep | bfd | bdu | bjq | bawk | bdiff | bsort |

Use `command diff` to bypass an alias once or start a shell with
`BLOOD_SHIM_OFF=1 zsh` or `BLOOD_SHIM_OFF=1 bash`. Scripts retain their
normal command names. Use `bin/dev-stack toolchain --json` for the offline
inventory and `bin/dev-stack dashboard --tab toolchain` for the native view.
**Review** collects version differences, stale metadata and compatibility
warnings. The table opens directly. **Compact** changes row density. Reopen after sync or installation.

## Monitor projects

```sh
bin/dev-stack enroll ~/Projects/labs/example
bin/dev-stack enroll ~/Projects/labs/example --apply
bin/dev-stack sync
bin/dev-stack projects
bin/dev-stack opportunities --json
bin/dev-stack dashboard
bin/dev-stack dashboard --text
```

Only explicit enrollment adds a root. Preview reads eligible files for a
count. The first successful scan establishes the baseline for each source.
Subsequent scans compare upstream tips with each project's last successful
revision. `scan --project ID` limits indexing to one project. Other projects
keep their cursors. `unenroll ID --apply` removes its inventory and findings.
Reports are private under `~/.local/share/dev-stack`. Keep that directory
mode 0700. A daily fetch grows the shallow Git caches over time.

Tracked files are the default. For a checkout with pending work, repeat
`--include` at enrollment for each untracked file you want indexed. Use exact
paths relative to the project. The private enrollment keeps this list. Git
ignores and symlink checks still apply. No files are staged. To inspect recent
upstream history without waiting for the next change, compare a project's
current cursor with an ancestor up to 100 first-parent steps back.

```sh
bin/dev-stack enroll "$PWD" --include dashboard/main.blood
bin/dev-stack enroll "$PWD" --include dashboard/main.blood --apply
bin/dev-stack sync
bin/dev-stack history PROJECT_ID blood 50
bin/dev-stack history PROJECT_ID psychoscript 50
bin/dev-stack history PROJECT_ID rune 50
```

History deepens the official local Git cache if necessary and compares the
two endpoints. Changes introduced and reverted within the range disappear
from that diff. History preserves existing decisions and sync cursors.
Run one history command per source of interest. Automatic leads leave the
queue when their symbol disappears and return if it reappears.

### Review the feed

The feed opens on **Priority** and stays on one finding until you choose
another. It shows the project, local file and symbol alongside the upstream
excerpt, the reason for the match and a suggested check.

- **Priority** includes explicit watches first, then automatic matches on
  removed or edited implementation lines and deprecation mentions. Recognized
  test, docs, example and website paths stay in All unless explicitly watched.
  These are leads to verify.
- **All** also includes routine uses, tests and documentation. When Priority
  is empty, All remains available. No findings are dismissed by filtering.
- **Index** (`/` or Ctrl/Command K) lists individual findings and filters by
  category. Choose a row to return to the feed. Escape closes the index.
- Use the arrows to move between findings. **Show evidence** or Enter
  reveals the original excerpt, revision range, link and explain command.
- **Defer 7 days**, **Dismiss** and **Resolve** stage decisions. Use **Staged**
  to review them and **Undo** to reverse a choice. **Save & close** applies
  the batch in one SQLite transaction. If any item has already been closed or
  deferred, reopen to get current state. Closing without saving discards the batch.

Launch other views with `--tab projects`, `--tab upstreams`, `--tab config` or `--tab toolchain`.
Use `bin/dev-stack dashboard --focus FINDING_ID` to open a specific finding,
including a lower-priority reference. `--detail` expands the first finding.
The terminal feed (`--text`) lists priority findings. Use `--text --detail`
for all findings and their evidence, or `--text --focus FINDING_ID` for one.
Text and render modes never save decisions. Local line numbers refresh with
the index. The upstream link stays pinned. Reopen after sync.

On Linux with Vulkan,
`bin/dev-stack dashboard --render /path/to/new.png` renders without a window.
Treat screenshots as private when projects are enrolled.

Blood recognizes qualified references including `std.os.args`, `ui.Theme.dark`,
`rune::text` and `Host.fn` in tracked source files. It skips line comments and basic single-line quoted examples, and the host excludes ignored files, symlinks and common generated
directories. Files above 512 KiB are skipped. Automatic symbols are case
sensitive. Explicit watch phrases use normalized, case-insensitive substring
matching. Each scan prefers an added line over a removed one for the same
phrase. A deletion links to the old revision. For a one-line replacement the
inspector shows both sides. Excerpts are limited to 400 characters of upstream
text. The index stores local symbols and line numbers without local code lines.

Matches are lexical leads. An upstream caller or test can mention a symbol
even when the API is unchanged. Aliases, re-exports and semantic equivalents
can escape detection.
Keep explicit watches for decisions that depend on behavior.

### Record a workaround

Track `.agents/upstream.toml` in the project, or keep the same format privately
under `~/.local/share/dev-stack/watches/PROJECT_ID.toml`. Watch IDs must be
unique within the project. The target must be a regular file tracked by Git or explicitly included at enrollment.

```toml
version = 1

[[watch]]
id = "variable-rows"
implementation = "src/ui/list.rs"
symbol = "visible_rows"
upstream = "rune"
keywords = ["variable row height", "variable-height rows"]
reason = "Preserve keyboard focus while scrolling mixed-height rows."
review_when = "Compare upstream focus retention and scroll position."
```

Review with `explain ID`. Use `dismiss ID`, `resolve ID`, `defer ID --days 30`
or `reopen ID`. Decisions apply to the matched evidence. Scans never change
project code. A failed scan reports stale data and retains the previous cursor.
Run sync again after fixing the cause. The monitor rejects non-descendant
history and excessive diffs. Review the new baseline before removing and
re-enrolling an affected project, which clears that project's decision history.

## Sync skills and the System Map

Sync follows Anomaly's `dev` branches for Blood, Rune, PsychoScript, Thorn and
Casket, `main` for anomaly-rune-ui and `master` for homebrew-tap. It records
changed Blood apps, stable version tags and formula versions without running
formula code. A tag lookup failure preserves the previous version and marks
the tool metadata stale. Sync leaves installed tools and build pins unchanged.
It stages README and skill Markdown, including
reference pages, without executable helpers. Use `bin/dev-stack skills --json`
to locate private snapshots and their commit IDs. Only repositories publishing
`skills/NAME/SKILL.md` supply activatable skills.

After reviewing the staged files use `bin/dev-stack approve blood FULL_SHA`.
This checks the content digest and creates a managed link in
`~/.agents/skills`. Existing user-owned skills are preserved. Use
`bin/dev-stack rollback blood PREVIOUS_FULL_SHA` for the previous approved
version. New revisions are staged automatically. Activation remains explicit.
A [local maintenance skill](../skills/anomaly-stack/SKILL.md) explains the
workflow independently of upstream instructions.

```sh
bin/schedule-stack --run
bin/schedule-stack --check
bin/schedule-stack --apply
bin/schedule-stack --remove
```

Run once to sync and refresh the managed System Map. Check previews a daily
systemd user timer on Linux or a launchd agent on macOS. Apply enables it.
Remove disables it and preserves cached evidence. Remove before moving the
checkout or changing the Node installation path. The scheduler refuses to
overwrite modified job files. For ephemeral hosts use the one-shot command
at task startup. Shell startup never contacts the network.


On Linux without a user systemd session, use `bin/schedule-stack --check --portable`
then `bin/schedule-stack --apply --portable`. This starts a user process immediately
and installs an XDG desktop autostart entry. A file lock prevents duplicate
workers. A successful run schedules another in 24 hours. Failures retry after
one hour. The dashboard shows the saved due time in UTC. Suspended machines
cannot run jobs. After a restart without desktop login, reapply the portable
job to resume. `bin/schedule-stack --remove` removes autostart and the worker
exits within a minute of finishing any current run.
