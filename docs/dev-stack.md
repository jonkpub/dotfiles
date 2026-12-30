# Workstation development stack

Blood implements the headless API, planner, reference index, patch parser, literal matcher and Switchblade plugin.
Blood calls Git and sqlite3 directly and audits profile links. Manual TOML
watches use `btoml` from the Blood tools and Perl's Unicode tables for
non-ASCII phrases. The monitor sends no project source to upstream.

Run `zsh tests/native-test.zsh` after building the core to exercise local Git
mirrors, scheduled sync, history, review decisions and skill rollback. The
test uses a temporary home and allows only local Git transport. Run
`zsh tests/desktop-test.zsh` to check the CLI and private pairing.

## First run

For [Omarchy on a Mac](omarchy-mac.md), use the separate ARM64 or Intel instructions.
The Switchblade and Thorn steps below apply to supported launcher targets.

Read [bootstrap.sh](../bootstrap.sh) before running it. From a checkout,
`bash bootstrap.sh --preview` shows the plan and `bash bootstrap.sh --local`
applies it. The remote command in the README clones the main branch into
`~/dotfiles`. Set `DOTFILES_DIR` to choose a different absolute path.
Repeat runs reuse the expected origin without pulling over changes.

- The x86-64 Linux installer uses sudo for packages through apt, pacman or dnf.
  These include Python 3 for Switchblade, Git, sqlite3, Perl, Zsh, build tools,
  certificates and desktop runtime libraries. Casket
  supplies the pinned compiler and development headers. The Linux build
  targets glibc 2.38+ and needs a Vulkan driver for the window.
- On macOS, accept Apple's Command Line Tools dialog if prompted. Keep
  `~/.local` writable by your user; folders created earlier with `sudo` are
  reported before building with a `chown` remedy. If an OS update leaves the
  tools installed without a package receipt, Thorn cannot identify them, so
  setup uses the host Blood build and prints how to reinstall the tools. To
  reinstall them, first make sure local hosts or privacy filters do not block
  Apple's Software Update hosts, then use Software Update or
  `xcode-select --install`.
- Compatible Blood 0.0.28 and Thorn 0.3.12 are reused.
  Missing versions are downloaded into the checkout's ignored
  `.build/runtime` and verified against pinned SHA-256 hashes. The workspace
  launcher adds them to its own PATH. No system toolchain
  is replaced.
- The first sync enrolls only this checkout. If upstreams are unavailable,
  retry with `workspace sync`. Daily runs are optional. On a Linux host
  without a graphical session, `workspace integrations` offers the same
  selections in a terminal. `workspace integrations --text` is read-only.

### Choose integrations

Open **Dotfiles Integrations** and select a tool and mode. Confirm the
action to run it in the background. Refresh **Dotfiles System** for the
result. Only one integration or manual sync runs at a time. Interactive
installers can also run from the terminal with `workspace apps`.

| Selection | Settings and effects |
| --- | --- |
| OpenCode | Repo defaults, dark or light. Overrides live in the private system-map directory and apply only to `workspace code`. |
| Hex | Keep the current shortcut mode, hold to talk, or toggle. The CLI applies only the selected setting. Select a speech model and grant microphone access in Hex. |
| Darkline | Linux reader plus CLI, or just the CLI. Existing binaries are kept. |
| Blood tools | Build the twenty-one utilities with Thorn. Open a new shell for aliases. |
| Graft and Netwatch | Separate source builds. If Cargo is absent, use a verified rustup installer with private directories under `.build/runtime`. No shell profiles are changed. |
| Niri shortcuts | Available with an existing regular Niri config and Niri 25.11+. Validates a candidate include before replacing the config. A backup ending in `.before-workspace` is kept alongside it. Graft and Hex are separate selections. |
| Daily sync | Enable the user job or disable an existing managed job. Linux uses systemd or desktop autostart. macOS uses launchd. |

## Build

The optional search catalog needs a `sqlite3` CLI with FTS5. To check the
CLI on your path without opening a database on disk, run:

```sh
sqlite3 -batch -bail -init /dev/null :memory: 'CREATE VIRTUAL TABLE probe USING fts5(body);'
```

Install [Thorn 0.3.12](https://github.com/anomalyco/thorn/releases/tag/v0.3.12)
and use a host that supports Casket. Linux amd64 requires unprivileged user
namespaces and nested mounts. Use `bin/build-core --fetch`
for the host build without Thorn. The core uses Blood 0.0.28 and Clang.
The plugin uses the [latest stable Switchblade SDK](https://github.com/anomalyco/switchblade/releases/latest)
at a checked revision with its matching Blood toolchain and LLVM
`wasm-ld`. The build helper also detects the linker shipped with the local
Rust toolchain. Switchblade needs a graphical session on Wayland or X11
on Linux. Linux desktop activation uses systemd user units.

```sh
bin/build-stack core
bin/build-switchblade
bin/workspace switchblade --apply
bin/workspace service --status
```

The launcher installer reuses an existing Switchblade executable or downloads
the latest stable release and checks the asset digest from GitHub. For Linux
ARM64, [build the launcher locally](omarchy-mac.md#build-switchblade-on-arm64-linux). On macOS it also verifies
the signature before placing the app in `~/Applications`. Linux uses
`~/.local/bin/switchblade`. Review any modified plugin or user unit before
removing or reapplying it. The service uses a
per-user key in a mode 0600 file and a privately paired WASM copy. Never
commit or transmit either. Validation and installation of the native launcher
use a disposable private home and a minimal environment, without inherited
agent API tokens, SSH-agent sockets, proxy or loader settings. The GUI launch
retains only necessary desktop/display context. This limits environment
inheritance; it is not an OS sandbox for a native same-user executable.
Key-bearing plugin files, directory and receipt must be owner-private before
publication. macOS additionally rejects extended allow ACLs on held key and
plugin descriptors; a POSIX 0600 mode alone is not enough. The plugin can send local HTTP requests and show toasts. It
cannot choose executable paths or issue arbitrary shell commands.
If setup fails after enabling a new resident service, the plugin/receipt
rollback preserves its recovery journal but may leave that service enabled.
Inspect `workspace service --status` and `--check`; explicitly remove only
the exact matching managed unit if it is a failed fresh setup. Never stop
an existing user-managed service merely to roll back a plugin.

The existing monitor database, cursor and review formats are unchanged.
The Blood service reads the existing SQLite row and serializes writers with a file lock. It queues installation jobs through `bin/workspace-action`. A sync uses the same workstation
binary in scheduled mode. The daily timer stays independent of the launcher.
`workspace service --check` previews the unit, `--apply` starts or restarts
it and `--remove` unregisters the matching unit. Run `workspace updates` to
read the local database even with Switchblade and the service stopped.

## Managed launcher

`bin/build-switchblade` resolves the latest stable upstream release on every
build. The [last tested pair](desktop-parity.md#integration-evidence) is a
record of verification. The build writes an unpaired WASM template and a
`.build/switchblade-sdk` receipt with the tag, commit and template digest.
Use `bin/build-core` first. Keep the compiler, Zsh, Python 3, Perl with
Digest::SHA and JSON::PP, Git and `wasm-ld` on PATH. For Linux ARM64 use
the [native build or matching archive](omarchy-mac.md#build-switchblade-on-arm64-linux).

```sh
bin/build-switchblade
bin/workspace switchblade --preview
# Quit any current Switchblade instance after saving work.
bin/workspace switchblade --apply
bin/workspace service --status
bin/workspace switchblade --start
bin/workspace switchblade --show
```

`--apply` can install a missing host on supported platforms. For a version
mismatch, retain the old host and install the matching stable host before
retrying. Keep the previous checkout, `.build` outputs and matching user
unit available privately until verified. The installer stages a private
plugin and keeps the prior plugin and receipt until authenticated activation
succeeds. A failed activation attempts to restore that pair. Inspect any
reported `.plugin-*` directory in the launcher configuration and `plugin-*`
journal under `~/.local/share/workstation/service/` before retrying. After a
successful install the installer removes its verified temporary backups.
Never upload a paired module, service key, settings or backup.

Use `--start` at login and `--show` for a shortcut. Do not enable the
app's own login item: a direct launch can scan Home. The wrapper supplies
a private, empty, read-only `--root`, verifies the socket peer, process,
version, plugin and **zero** native file entries, and refuses to reuse an
unverified launcher. Quit it and retry `--start`. Blood owns the opt-in
catalog. The wrapper passes upstream `--dev` to prevent an automatic update
from restarting without the root constraint. This changes the developer
pinning shortcut (Command/Control-Shift-P); rebuild explicitly to update.
The normal store is supported. An optional `SWITCHBLADE_HOME` must be a
separate canonical directory under Home. A custom development session may
restore UI state; the wrapper refuses it. Custom socket overrides are unsupported.

### Optional shortcuts and rollback

`workspace routing --pin apps review status` previews root pins. You can
also pin `todos`, `health`, `toolchain`, `screenshots`, `files` and `power`.
For the last three, add `--hide-builtins` to hide duplicate root results.
Only Search Files has a corresponding Linux built-in. To preview aliases,
use `workspace routing files=find reveal=show`. Aliases affect
ranking. Pins select the exact extension command. Neither changes global
hotkeys or disables system services. With the launcher **quit**, repeat the
same command and order with `--apply DIGEST --quit-confirmed`, using the
digest from the preview. For rollback use `--rollback DIGEST --quit-confirmed`
instead. Save your existing settings privately first. The helper requires
an existing v2 settings file and refuses a stale snapshot. If the launcher
re-saved settings, undo the reviewed entries in its UI. Recheck any existing
shortcuts and application callers after changes.

### Dashboard and widgets

New pairings with no saved widget layout start with **Apps · Review · System**.
An upgrade preserves your existing order and disabled cards. With an empty
search and the first result selected, press Up, then Left or Right and Return.
In a Dotfiles panel use Command on macOS or Control on Linux plus **1** for
Apps, **2** for Review or **3** for System. **Actions** lists the shortcuts
available in the current view. Finish or cancel a form before switching.
Switchblade can leave your previous filter in the search box. The new
panel opens in full. Select the old text and replace it to filter that panel.
In System, an exact tile title takes priority over matches in descriptions.
Files and Screenshots link to each other. Power, Startup, Processes and
Maintenance link to System Health.

| Home card | What it shows | What Return opens |
| --- | --- | --- |
| Apps | Browse | Searchable system applications |
| Review | Open tasks and workstation findings | New to-do, priorities, findings and completed tasks |
| System | Platform and sync state | Health, Toolbelt, configuration, sync and desktop tools |
| To-dos | Local task counts | All tasks, including completed ones |
| File index | Catalog and location counts | Files |
| Power | Blood hold and session count | Power |

The last three cards are optional. Open **Widgets** to toggle a card with
Return or move it with Option/Alt + Up or Down. Root shows up to three.
To adopt the new row in a saved layout, preview `workspace routing --home`.
This explicitly enables Apps, Review and System, including any of the three
you disabled. Other slots keep their order and enabled states. If no layout
exists yet, save one in Widgets first. Quit Switchblade and keep the full
preview digest, including its suffix.

```sh
workspace routing --home --apply DIGEST --quit-confirmed
# To undo, quit again and use the same digest.
workspace routing --home --rollback DIGEST --quit-confirmed
```

Rollback checks the exact layout, location and permissions. If you changed
the layout afterward, use Widgets to restore just the cards you want.

**Ask AI:** press Tab on an empty Root search to open chat. With text in
the search box, Tab can accept a completion or submit the text. Open chat
first if you want to review a prompt before sending. The extension sends
no tasks or previews to an AI service.

**Apps** shows up to 48 eligible system applications, 14 per page. Use
**More apps** or type part of a name to search directly (up to 12 matches).
The adapter checks `/System/Applications` and its Utilities folder on
macOS, or `/usr/share/applications` with simple `/usr/bin` launchers on
Linux. It excludes untrusted entries. Review the path before confirming.
The adapter checks the selection again before launch.

**Review** combines open to-dos and findings from enrolled projects. Use
**New to-do** or Command/Control + N. Enter a single line of up to 180 UTF-8
bytes. On a task, Return marks it done; use **Actions** to pin, edit or
delete it. Deletion requires confirmation. Use **All to-dos** to reopen
a completed task. The local list holds 48 tasks including completed ones.
Use `workspace dashboard --tab todos` to open it directly. Tasks remain
available if the workstation service is offline. They use Switchblade's
per-plugin storage on this device. Keep that storage private; avoid entering
secrets. Task titles stay out of home cards and workstation requests.

**System** opens with `workspace dashboard` or **Dotfiles System**. Filter
the grid and press Return. **System Health** shows the enabled or paused
state of Files, Search and Power. Open it for resource use, dependencies
and rollback. **Toolbelt** counts tools on the service's PATH; open it
for versions, repository pins and release comparisons. The service can
reuse tool results for 30 seconds. **Refresh** probes again. A newer release
does not change a repository pin. **Up to date** and **Out of sync** group
upstream snapshots by sync health and pending reviews. A missing, failed,
future-dated or more than 48-hour-old sync needs attention. **Sync upstreams**
requires confirmation. The separate **Dotfiles Reveal** command consumes a
temporary file-manager selection.

Home cards show snapshots. Review, System, To-dos and Power request a
refresh every minute while visible; Apps and File index use two minutes.
**Check service** or **Offline** means the workstation could not answer.
Run `workspace service --status`. **No hold** can coexist with a comparison
session or another app's sleep assertion. The cards do not scan folders or
show paths, queries or task names. For authenticated terminal checks use
`bin/workspace-query summary`, `bin/workspace-query card-files` and
`bin/workspace-query card-power`.

### Filename previews

Type part of a name in Root for up to five one-line results. Use at least
two characters. Names with spaces need an extension (try `weekly plan.md`).
Switchblade can leave its own search command highlighted. Use the arrow
keys to select the filename before pressing Return for **Preview text**.
For a larger preview, open **Dotfiles Files** and move between results
to update the detail pane.

- A filename-only grant shows location, modification date and size. Choose
  **Preview text** (Command/Control + Y in Files) for a one-time read of
  a supported text file up to 64 KiB. This does not index its contents.
- With an approved content index, typing an exact filename in Root or
  selecting a result in Files can show up to 420 bytes of indexed text.
  The service rechecks the grant, access and file identity. Search again
  if the file changed. It filters suspected secrets, but this check can
  miss sensitive data.
- Switchblade sends Root queries to the inline provider. The extension
  sends plausible names only to the paired loopback service. Neither a
  path nor a command prefix triggers a wider walk. Use the Files panel
  for the search modes below.

## Desktop panels

Search for **Dotfiles** in Switchblade or use the commands in the README.
Append `--text` for a read-only terminal view, for example
`workspace processes --text`. Each view reads current state when opened or
refreshed. The service does no continuous process sampling.

- **Files** browses Projects, Documents, Downloads, Pictures, Desktop and the
  read-only dotfiles checkout. Browse 60 entries per page, sort by name,
  size or date, select Reveal in folder, or open a file to inspect metadata.
  Edit actions include favorites, new folder, rename, duplicate, clipboard
  copy/move, gzip and recoverable moves. Switchblade asks before writing.
  Undo a move, rename or workspace Trash from Locations. Workspace Trash is
  private to the service, only for Projects and Downloads. Linux also offers a separate
  desktop Trash action for eligible same-device files. Restore those through
  the desktop file manager. On macOS, eligible local files offer viewer actions.
  macOS system Trash requires a local regular file and access to the user's
  Trash. Locations can restore an unchanged item to its original name if the
  destination is still free. If access is unavailable, choose workspace Trash
  explicitly. There is no fallback deletion.
  Select up to 16 files in Projects or Downloads, open the selection in
  Locations and enter a prefix. Check all destination names before confirming.
  Each renamed file gets an undo entry. A failure triggers an attempt to
  roll back completed renames. Check Locations if a conflicting edit blocks undo.
  Review populated local folders before moving, renaming or using private
  Trash. The review checks up to 4,096 entries and 32 levels. Hidden files,
  symlinks, packages and changed descendants can block the operation.
  Duplicate or paste reviewed local folders on the same volume up to 256
  entries and 16 MiB. Failed staged copies can require manual inspection.
  Folder moves require a shared volume. For eligible local regular files in
  Projects or Downloads, review a cross-volume move up to 1 GiB. The source
  stays on its original volume in `.workspace-transfer-ID/original`. Undo
  restores it and retains `.workspace-transfer-ID/copy` at the destination.
  Budget space for both. Preserve those directories and the journal during
  recovery. Verify the original and the destination before disposing of any
  retained data. Changes, collisions or unsupported metadata can stop recovery.
  Cross-volume moves over 16 MiB and plain copies over 32 MiB run in the background.
  Refresh Files for progress, cancellation or interrupted-copy cleanup.
  Gzip inputs remain limited to 16 MiB. Existing destinations are preserved.
- **Reveal** accepts up to 16 reviewed locations. Use `workspace reveal --text
  --items PATH` to inspect or `workspace reveal --folders PATH` to send a
  folder. An authenticated, single-use handoff expires after ten seconds.
  Paths stay out of launcher queries. Linux `workspace reveal --listen`
  offers FileManager1 in the foreground when the bus name is free. Stop
  with Control-C. Existing file managers keep their name.
- **Files window (macOS)**: `workspace window` or `workspace window file:///absolute/path`
  opens the on-demand AppKit companion. Each tab has its own history and
  selection. Review Quick Look, sharing, incoming drops and copy-only
  outbound drags. This does not register a default file manager.
- **Notes and ZIP** operate on eligible local files under Projects or Downloads.
  `workspace note set PATH` reads 1–1,024 UTF-8 bytes from stdin. Use
  `show`, `clear` or `undo` for the current file version. Notes stay private
  to the workstation and have one undo level. `workspace archive create ABSOLUTE_PATH`
  previews a single uncompressed UTF-8 `.txt` or `.md` file up to 256 KiB.
  Repeat with the printed `--apply --expect DIGEST` to create a private
  sibling. `workspace archive extract ABSOLUTE_ZIP` accepts only the same
  canonical format and proposes a new `-extracted` sibling. Neither action
  overwrites an existing path. General ZIP downloads are unsupported.
- **Search** uses only enrolled locations for ordinary filename queries,
  including after catalog removal. Explicit `walk:TERM` searches Projects
  and dotfiles on demand with bfd or fd, without enrolling either tree.
  `app:NAME` lists applications using the platform adapter. Selection is
  checked again before launch. To add a location, browse a trusted folder and choose
  **Search settings for this folder**. Choose the narrowest suitable mode.
  Start with filenames. Each content mode needs a separate decision for that
  location. To change modes, remove the location and add it again.
  Basic text includes supported small source files and notes. Document mode
  also extracts up to six PDF text pages and uses local
  English OCR on PNG and JPEG files up to 4 MiB. On Linux, install Poppler
  utilities and Tesseract with English data for those optional features.
  Source mode (`workspace search add-code Projects/demo`) adds C/C++, Go,
  Java, JS/JSX, Python, Swift and TS/TSX. Scan mode (`add-scans`) adds
  first-page OCR to document mode for image-only PDFs up to 4 MiB. Linux
  needs pdftotext, pdftoppm and Tesseract. Existing approvals stay unchanged.
  Add a local catalog label with `workspace search tag Projects/demo/file.md work`
  and query `tag:work` in Files. Use `untag` to remove it. These labels expire
  when the indexed file changes and are separate from filesystem tags.
  `workspace search tags-on LOCATION` grants live tag lookup for that
  enrolled directory. Check with `tags-status` and revoke with `tags-off`.
  Native tags stay out of the database. Removing or replacing a location
  invalidates access. Repair rechecks grants before retaining text.
  Search in Files with `index:notes`, `text:release notes`, `kind:pdf` or
  `shots:example`. **Dotfiles Screenshots** searches indexed folders by
  filename or screenshot metadata. Try `fuzzy:rpt`, `path:demo/src` or
  `symbol:stream_items` in Files. Symbol lookup requires approved text.
  Save a local query with `workspace search save reports fuzzy:rpt`.
  List with `workspace search saved`, run with `workspace files saved:reports --text`
  and remove with `workspace search forget reports`. Saved queries persist locally.
  The watcher retries after resource deferral. Use manual refresh if needed.
  Switchblade's built-in screenshot
  command still uses Spotlight on macOS.
- Index contents live under `~/.local/share/dev-stack/search.db`. The database
  contains local text in readable form. Filtering common secret names is
  best effort. Only add trusted, nonsensitive folders. Use the folder panel
  to refresh or remove a location. `workspace search watch Projects/demo`
  watches an enrolled location in the foreground until stopped. No automatic
  home scan or permanent watcher is installed. CLI equivalents are
  `workspace search add`, `add-text`, `add-docs`, `remove` and `refresh` with
  a path relative to Home. Use `workspace search repair` to rebuild the text index.
  Filter modification times with `after:YYYY-MM-DD` (inclusive) or
  `before:YYYY-MM-DD` (exclusive) in UTC. Reapprove folders after replacing
  them. Use `workspace search clear` to discard the catalog.
- **Processes** displays the top CPU and RSS entries from ps, without command
  arguments. CPU is a platform-specific ps estimate. Shared pages count toward
  multiple processes. Duplicate names are informational.
- **Startup** shows non-Apple user jobs from launchd or enabled user services,
  timers and desktop autostart entries on Linux. Only the managed daily job
  can be enabled or disabled here. **Maintenance** reports estimated cache and
  tool sizes and the last scheduler result. Refresh Map regenerates the
  private map after ownership checks. It never clears caches.
- **Workspaces** uses the running Blood Spaceman dev agent when available,
  with classic Spaceman as fallback. Linux supports Hyprland (including Omarchy),
  niri, Sway and numbered desktops via wmctrl on X11. The service must inherit
  the graphical session's compositor environment. A compositor may create a
  desktop on first switch. Do not run two tiling managers concurrently.
- **Power** combines up to 16 requests. Enter minutes (1–720), `forever`,
  `until 18:00` or a trigger. Examples include `daily 09:00-17:00`,
  `app Code`, `downloads`, `cpu 70`, `battery 55`, `volume SSD`,
  `usb Keyboard`, `audio`, `external`, `mirror` (macOS) and `ac`.
  `focus Code` matches the foreground application by name or bundle ID on
  macOS. Linux uses the compositor's class or app ID on Hyprland, Sway and
  niri with jq, or the window class on X11. `idle 5` matches at least five
  minutes of inactivity on macOS, GNOME Wayland with gdbus, or X11 with
  xprintidle. `interface en0` matches an active interface with an IP address
  (Linux needs iproute2). A tunnel interface alone cannot verify VPN routing.
  Unsupported or unavailable sensors leave their triggers waiting. Join up to
  four conditions with ` + `. Additional conditions include `below 20` and
  `vpn Work` where supported. Prefix with `display ` for display and system.
  Linux needs systemd-inhibit for idle and sleep. Display mode also requires
  gio-unix-2.0 at build time and a running ScreenSaver D-Bus provider.
  Run `workspace awake -- make test` or `workspace awake --display -- make test`
  to hold a request while a local command runs. The command is passed as
  arguments without shell evaluation. Exit status 125 indicates a refused
  grant before launch or a command that itself returned 125. The owner checks
  the wrapper PID and start time every ten seconds for orphan cleanup.
  Use `workspace power owners --text` to inspect visible OS inhibitors.
  Enter `once app Code`, `once downloads` or `once downloads + ac` for
  an already active condition.
  These sessions end on the first check without a match and do not rearm.
  The 15-second sampling interval can miss a rapid app restart or a short gap.
  On macOS, `workspace power --start 'compare display 15'` compares a trial
  decision with Amphetamine without adding an assertion. Match existing
  rules first. For an indefinite manual display session use
  `workspace power --start 'compare display week'`. Use `compare week` for
  system-only. A week runs for seven elapsed days and cannot be extended or
  combined with another comparison. The owner samples the observed assertion
  about once a minute. A match covers only system and display sleep. Check
  lock, screen saver and lid separately. After owner loss the service may
  resume only a valid comparison up to its original deadline. It never
  restores a manual assertion. Gaps and missing historical timestamps
  prevent certification. Run a new full trial if coverage is incomplete.
  `workspace power --transitions` reads a bounded macOS power log and
  reports aggregate counts. An empty result cannot establish physical behavior.
  Inspect `workspace power history --text` for the last 64
  aggregate transitions. The optional `drive 15` requests disk idle prevention
  across all drives and can increase power use.
  The separate `workspace power --drive-alive MINUTES` runs in the foreground
  on macOS for 1–60 minutes. Select and confirm a public, 4,096-byte,
  mode-0444 `DriveAlive.public` file without extended attributes at the
  root of a local USB HFS+ volume mounted read-only with `nodev`. It
  requests an uncached read each minute. Actual disk activity depends on
  hardware. Control-C or pausing power stops the loop; no assertion is held.
  `workspace power --start 'ac + app Code'` arms an example trigger.
  Inspect with `workspace power --text` and use `--end ID`, `--pause ID`
  (toggles a trigger) or `--extend ID` (15 minutes). `workspace power --stop`
  releases all workstation requests. Other apps keep their own assertions.
  Requests outlive the launcher. Reboot or loss of the assertion owner
  discards them. An unexpected inhibitor exit clears the active session
  collection on the next check, normally within five seconds.
- **Health** shows the latest check, current dependencies and aggregate CPU
  and RSS by process group. `workspace health --sample 10` prints ten samples
  at one-second intervals without installing a collector. CPU intervals vary
  by OS and RSS can count shared pages twice. `workspace health --interval 30`
  compares CPU time for matched processes over 30 seconds; 100% means one
  logical CPU. The two window visibility readings describe the endpoints only.
  `workspace health --dependencies` checks platform capabilities without
  changing ownership. On macOS, `workspace health --cloud-index` requests
  aggregate File Provider counts. Pending indexing does not measure pending
  uploads. Diagnostics can create log traffic; sample sparingly and collect
  passive evidence separately. `workspace cloud-plan ABSOLUTE_PROJECT AREA`
  is a lexical-only migration preview on macOS: source, destination,
  provider residency, links and collisions remain unverified. It never probes
  provider paths, moves a project, downloads placeholders or resets a provider.
  The Blood and Cocoa Files processes must set and read back the process-wide
  Darwin no-materialization policy before operating. If this cannot be verified,
  they fail closed. Guarded indexed search remains available; macOS `walk:`
  external fd/bfd search is held until the child policy can be independently
  verified. Darwin upstream project enrollment/sync/history and Git-derived
  map observations are held because external Git/btoml path traversal is not
  independently verified. Existing monitor state remains readable. SQLite
  catalog work on Darwin uses a separately guarded invocation of the actual
  running Blood binary with the native SQLite library; it accepts only owned,
  local, resident monitor/search database paths and checks FTS5 availability,
  rather than relying on a caller-provided or PATH SQLite executable. The
  native SQL boundary checks local, trusted directory ownership and permissions,
  rejects allowing or unknown extended ACL entries, and rechecks database/
  sidecar type, ownership and residency before and after SQLite opens. Each
  check compares current descriptor/name identity; it does not pin the same
  inode across the SQLite open itself. SQLite uses no-follow open flags. The
  kernel-derived executable path is also checked through trusted ancestors
  and its current descriptor when a SQLite-using route needs it, not pinned
  to the running text inode. Metadata-only and sealed build commands do not
  require SQLite executable identity; SQLite work fails closed if it cannot
  be verified, and an inherited caller value is always cleared. This does
  not claim an adversarial same-user filesystem race is impossible.
  Linux search behavior is unchanged. This guarantee is scoped to automatic
  path traversal in the verified processes. Explicit user-approved open,
  sharing, dragging, archive and copy operations can hand content to other
  applications; arbitrary external content processes are not claimed guarded. Use `workspace health --rollback`
  to preview the available switches. The plugin asks before pausing a feature.
  On macOS, Health can hide an inactive OpenCode Dev window after confirmation.
  The action rechecks the app identity, PID and foreground state. Use Command-Tab
  to return. It leaves the app and sessions running.
  Toolchain results are cached in memory for up to 30 seconds. Refresh forces
  a new inventory. Install and sync invalidate the cache.
- **Dictation** delegates microphone access and transcription to Hex.
  Start, finish and discard apply to the active Hex recording.

Use `workspace feature files off`, `workspace feature search off` or
`workspace feature power off` to pause new operations independently. Replace
`off` with `on` to resume. Stop existing sessions and foreground watchers
separately. Pausing preserves user files and the index. See the
[desktop parity checklist](desktop-parity.md) before replacing OS services.

Run `zsh tests/panels-test.zsh` for isolated path checks, invalid control
rejection and simulated Linux window dispatch. After rebuilding, use the
[managed launcher procedure](#managed-launcher). A running launcher must
be restarted if its plugin generation changed.

## Desktop tools

`bin/workspace setup` previews the workspace. Add `--apply` to build and
install. The script uses Thorn when available. With `--host` or without
Thorn it uses the host compiler. If needed it fetches a
temporary Blood 0.0.28 release verified against `core/SHA256SUMS`.
Even with `--no-sync`, a build may fetch dependencies. The underlying
`install-core` command stays strict unless given `--keep-local`.

**Dotfiles Config** and `workspace configs` use the active Blood profile.
Opening a file validates the selected name against the planner first. Use
`workspace edit NAME` for a terminal editor. Review changes with `git diff`
and keep secrets in local overrides.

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

On macOS, these optional GUI companions stay local rather than in the shared
profile Brewfile:

- [Ghostty](https://ghostty.org/): install the Homebrew cask and symlink
  `Ghostty.app/Contents/MacOS/ghostty` into `~/.local/bin/ghostty` so
  `ghostty +validate-config` works from a shell.
- [terminal-browser](https://github.com/zenbu-labs/terminal-browser): install
  the Homebrew cask, run `terminal-browser setup`, and launch it inside
  Ghostty rather than an embedded terminal. Telemetry defaults can be turned
  off with `terminal-browser config set telemetry.usage off` and
  `terminal-browser config set telemetry.crashReports off`.
- [Rex](https://www.superlogical.com/rex): install the latest DMG into
  `/Applications`, link the bundled helper
  `Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex` into
  `~/.local/bin/rex`, and run `rex skill setup`.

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

Run `bin/build-blood-tools` with Blood 0.0.28 to compile the twenty-one official
[Blood utilities](https://github.com/anomalyco/blood/tree/v0.0.28/apps)
into `.build/blood-bin`. The host build checks the exact release commit and
archives its package sources. Set `BLOOD_SOURCE` to reuse a matching Git checkout.
The additional explicit commands are `bhash`, `bwc`, `bsed`, `blood-sd`,
`blood-loc` and `bbat`; no new shell aliases are enabled automatically.
`bhash` is pre-alpha and unaudited; release verification continues to use the
system SHA-256 implementation, not `bhash`.

The source build includes `bbat` for highlighted previews, `bmd` for Markdown,
`bfzf` for noninteractive fuzzy filtering, `bwc` for counts, `bsed` for stream
edits, `bbench` for benchmarks, `bhash` for checksums and `bsqlite` for SQL
experiments. Run `bsqlite :memory: 'SELECT 42;'` to try it. Keep release
verification on shasum and the live monitor on the system sqlite3 engine.
The optional [Anomaly tap](https://github.com/anomalyco/homebrew-tap)
offers a smaller set of tools. Preview with `bin/dev-stack provision`. On Apple Silicon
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
Select a tool in Switchblade to inspect its version, release and pin. Reopen after sync or installation.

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
bin/dev-stack enroll "$PWD" --include core/main.blood
bin/dev-stack enroll "$PWD" --include core/main.blood --apply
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

Search **Dotfiles Review** in Switchblade. Findings are paged ten at a
time with explicit watches first. Select a finding to inspect its evidence.
Each confirmed **Resolve**, **Dismiss** or **Defer seven days** decision
checks that the finding is still open and commits immediately. Restore a
decision with `bin/dev-stack reopen FINDING_ID`. Use `workspace updates --detail`
for the full queue, or `bin/dev-stack explain FINDING_ID` for the complete
record. The monitor never applies upstream fixes automatically.

Blood recognizes qualified references including `std.os.args`, `ui.Theme.dark`,
`rune::text` and `Host.fn` in tracked source files. It skips line comments and basic single-line quoted examples, and the host excludes ignored files, symlinks and common generated
directories. Files above 512 KiB are skipped. Automatic symbols are case
sensitive. Explicit watch phrases use normalized, case-insensitive substring
matching. Each scan prefers an added line over a removed one for the same
phrase. A deletion links to the old revision. For a one-line replacement the
inspector shows both sides. Excerpts are limited to 400 characters of upstream
text. The index stores local symbols and line numbers without local code lines.

Both daily and manual scans use the [Blood batch worker](../core/scan.blood).
Rebuild the core after updating the checkout. The host passes up to 128 files
per batch and shares each patch across projects at the same upstream revision.
A revision range can contain up to 8,192 eligible files and 256 MiB of patches.
Each batch is limited to 12 MB of patch text and 200,000 nonempty changed lines.
If a batch fails, the affected source keeps its previous cursors for retry.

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

## Reconcile Blood releases and project guidance

`bin/blood-reconcile --preview` checks the official stable release, verifies
the platform checksum metadata and resolves its exact tag commit. The Blood
planner compares that release to the workstation pin, installed compiler and
version metadata of its canonical skill. Run `--refresh` to update the marked
private BLOOD_CONTEXT.md, which the System Map and AGENTS.md reference.
The scheduled maintenance run refreshes it too. A failed lookup publishes
an unverified status, never a guessed version or an executable release note.

`bin/blood-reconcile --project PROJECT_ROOT` compares the committed root Blood manifest toolchain and optional
`.blood-version` wrapper pin; it reads only those Git blobs, never scans or edits the
project. Linux local-Git admission is required; Darwin project scans remain held until a native no-hydration path is verified. Declaring the pin is not itself a migration. The project owner must
also align actual build/CI pins and register version-specific tests. A
candidate that fails any compatibility check remains on its development
branch; no deployment occurs.

For an explicit native-pinned project on a cloud/CI machine, prepare a candidate:

```sh
bin/blood-project-candidate --project /path/to/project \
  --archive /path/to/blood-VERSION-linux-x86_64.tar.gz \
  --scratch /private/scratch \
  --output /private/scratch/project-upgrade.patch
```

The adapter verifies the release archive, clones only dev into a disposable
HOME, strips inherited credentials, previews the official rewrite, applies it,
runs native check/lint/test offline inside a mandatory Bubblewrap filesystem and network sandbox, and writes a bounded reviewed patch. Unsupported sandbox hosts fail closed. A synthetic confinement probe must prove the host sentinel, credentials environment, host loopback and read-only Git/compiler mounts are isolated. The adapter bounds output, patch size and process time, but is not an aggregate disk quota; choose a disposable runner with adequate external capacity.
Projects with custom wrappers or uncached dependencies are held for their own
migration recipes. No push or deployment occurs here. A successful native gate
still requires the project's real browser, WASM, integration or application
tests before review and squash-merge. Put those gates in project CI.
Recheck from the exact dev base if it advances.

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
checkout. The scheduler refuses to
overwrite modified job files. For ephemeral hosts use the one-shot command
at task startup. Shell startup never contacts the network.


On Linux without a user systemd session, use `bin/schedule-stack --check --portable`
then `bin/schedule-stack --apply --portable`. This starts a user process immediately
and installs an XDG desktop autostart entry. A file lock prevents duplicate
workers. A successful run schedules another in 24 hours. Failures retry after
one hour. Suspended machines
cannot run jobs. After a restart without desktop login, reapply the portable
job to resume. `bin/schedule-stack --remove` removes autostart and the worker
exits within a minute of finishing any current run.
