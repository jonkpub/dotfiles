# Desktop service replacement plan

Use the resident Blood workstation service for state and policy, Switchblade for interaction, and small platform adapters for OS operations. Keep the CLI usable without the launcher. Ship each replacement independently. See [desktop usage](dev-stack.md#desktop-panels) for the implemented commands.

## Delivery and acceptance criteria

Use the checklist below as the
baseline and sections 0–4 as the detailed acceptance criteria. Track the exact
build and platform for every result. Keep personal settings and traces outside Git.

### 1. Establish a repeatable comparison

- Close the cancelled macOS private-file checks on [PR 15](https://github.com/jonkpub/dotfiles/pull/15).
  Rerun the affected jobs against the reviewed head. Verify installation, upgrade,
  rollback and pairing with a clean user account. Test a real logout and reboot,
  including Spaceman Dev starting once and classic staying disabled.
- Record the installed power rules, Finder workflows, Spotlight callers and shortcuts.
  For each, record expected outcome, permissions, fallback, test case, result and
  any remaining dependency. A missing permission or untested caller stays open.
- Verify the Blood-backed Switchblade Health view after login. Show service health,
  last successful check, remaining dependencies and a rollback action with preview.
  Keep evidence local, bounded and free of file names, queries and clipboard content.
- Establish idle, active and battery baselines before tuning. Compare equivalent
  workloads with the new feature on and off. Separate first-run indexing from steady state.

### 2. Run three implementation tracks in parallel

| Track | First deliverable | Follow-up | Evidence required before retirement |
| --- | --- | --- | --- |
| Power | Compare Blood decisions with installed Amphetamine rules without acquiring duplicate assertions | Fill trigger gaps, drive keep-alive, notifications, shortcuts, automation and a single launcher control with owner and expiry | Seven days with no unexplained mismatches, actual sleep and display transitions, no leaked assertions and a successful rollback |
| Files | Journal copy, move, rename and undo for populated folders, batches and large files with cancellation | System Trash, external Reveal, accessible navigation, drag and drop, providers, desktop and sharing | No lost data or silent overwrites in fault tests, verified metadata and undo, and every required external caller working without Finder |
| Search | Reconcile dropped events and permission changes, enforce CPU and battery limits and test rank quality | Tags, saved searches, content and OCR on approved fixtures, screenshot command routing, provider and application queries | All essential results, zero out-of-scope results, tested recovery and no required client still dependent on the index being retired |

Start the seven-day comparison for each candidate only after its required features
work. Repeat the affected tests after any behavior change. Search stays limited
to the two approved filename scopes. Use synthetic data for everything else
until additional locations and content modes have separate approval.

### 3. Test the integration and measure improvements

- Exercise actions from all 16 panels, including denied permissions, unavailable
  service, stale selections and cancellation. Test keyboard-only and assistive
  access. Prototype a companion Blood file window only if Switchblade cannot
  provide the required gestures, accessibility or multi-location navigation.
- Use macOS hardware for display, lid, battery, mounted drives, iCloud and login.
  Use Debian under Unkernel for repeatable service and filesystem faults. Repeat
  the latest build on an actual Omarchy desktop and native Mac hardware for
  Hyprland, graphics, portals, hotkeys, inhibitors and resume.
- Target warm filename p95 below 100 ms and local update visibility under two
  seconds on an agreed corpus. Compare recall and top-five relevance, idle CPU,
  memory, wakeups, writes and energy. Report regressions as well as gains.
- Independently isolate iCloud dependency churn and the OpenCode renderer.
  Compare equivalent runs after one reversible change at a time. Keep cloud
  projects in place until a move has a reviewed manifest, backup and approval.
  Check the effect of hiding the browser surface before changing any app settings.

### 4. Decide independently for each service

Retire in the order power, file workflows, search. A blocked track does not
block improvements elsewhere. Require a tested restore path before changing
defaults. Record any OS delegation explicitly. Keeping Finder or Spotlight for
a required system client is an open dependency even when the Blood UI is preferred.
After each approved switch, check login, exercise representative tasks and
restore the previous configuration immediately on data, privacy or sleep failures.

## Release checklist v3

**Retirement blocked for all three services.** The following records implementation
and test coverage for Switchblade extension 0.6.0. There is no automatic cutover.
A passing fixture covers only the stated behavior.

| Capability | macOS | Debian ARM64 VM | Omarchy ARM64 live VM | Remaining evidence |
| --- | --- | --- | --- | --- |
| Plugin and local service | 16 live panels loaded | Service and CLI | 16 panels on live Hyprland and systemd | Interactive shortcuts and native GPU |
| Manual and overlapping sessions | IOKit assertions and release verified | Mock inhibitor | Real logind acquire and release, overlap fixture | Physical sleep, display and crash behavior |
| Combined power triggers | Parser, timers and selected transitions | Fixture | Fixture | Power source, peripherals, network, idle, audio, lid and lock |
| File copy, move, rename, clipboard and gzip | Disposable files | Disposable files | Disposable files | Large folder trees, cross-volume moves and broader ACL coverage |
| Private Trash and undo | Collision and stale source tests | Same tests | Same tests | Real macOS Trash, provider restore and crash recovery |
| Desktop and provider workflows | Finder fallback | Pending | Pending | Drag and drop, tabs, desktop icons, network, iCloud, sharing, extensions |
| Scoped file and content search | SQLite FTS5 | SQLite FTS5 | SQLite FTS5 | Tags, ranking, saved-search interoperability and system clients |
| Watcher changes and deletions | FSEvents | inotify | inotify | Long outages, sustained load, offline volumes and battery use |
| PDF text and image extraction | PDFKit and Vision | Poppler and Tesseract | Poppler and Tesseract | Scanned PDFs, other languages and more formats |
| Screenshot lookup | Standalone command | Filename fixture | Captured desktop PNG | Built-in command and other Spotlight users still need testing |
| Feature switches | Tested | Tested | Tested | Full service rollback and login on each OS |

### Integration evidence

Last verified Switchblade build was **v0.1.8**. Resolve the newest stable release
for each new build. The macOS arm64 host used the notarized upstream app.
The [Omarchy 4.6.3 ARM64 image](https://github.com/omacom/omarchy/releases/tag/v4.6.3)
ran on Apple Virtualization with a read-only SHA-256 checked ISO, software
rendering and a RAM overlay. Both the launcher and extension were compiled
in that guest. See [Omarchy on a Mac](omarchy-mac.md) for fresh builds.

- macOS passed 23 Blood tests and 27 Zsh suites. All 16 commands were invoked
  with the launcher hidden. All 16 authenticated service endpoints returned
  well-formed rows. The launcher redacts live labels during inspection, so
  verify individual actions separately. A one-minute comparison matched
  the active display assertion once and expired without a duplicate assertion.
  A short command held system and display assertions and released both.
  A command in Omarchy returned its original nonzero exit code and released
  the corresponding inhibitor. Live NVMe, clamshell and lock tests are open.
- Omarchy passed 23 Blood tests, 17 desktop suites and Git/SQLite checks.
  Hyprland workspace switching and window focus worked. The guest granted
  a logind sleep and idle block and emitted both ScreenSaver Inhibit and
  UnInhibit. The owner reported zero sessions after stop. Authenticated
  pause and resume worked for each feature. All 16 plugin commands loaded
  without layout warnings. Service removal left the unit inactive.
- Debian ARM64 under Unkernel ran 17 desktop suites, service authentication
  and Git/SQLite checks. Repeating the desktop suites with the Omarchy
  profile checks configuration only. Desktop behavior was tested separately
  in the Omarchy VM. Online installation and native hardware remain open.
- Folder and copy tests use disposable fixtures. Linux desktop Trash tests
  validate same-device placement, escaping and collision handling. Restoration
  through GIO succeeded on Omarchy with a disposable Downloads file.
  OverlayFS can report different device IDs for directories and files.
  Compare the directory devices, preserve exclusive rename and verify the
  original file identity after the move. The macOS test substitutes a local
  move for the actual Trash API. Live permissions and Put Back remain open.
  Viewer choices and
  stale requests were checked without opening personal files.

Run `bin/build-core`, `bin/build-switchblade` and the suites in `tests/` on a
disposable checkout. Run `python3 tests/benchmark-search.py` for a synthetic
500-file text corpus. The event measurement uses a separate one-file scope.
These figures include query process startup and exclude any claim about a
full personal library. Large background refreshes can defer under load.

| Platform | Initial index | Warm filename p95 | Warm text p95 | Change visible |
| --- | ---: | ---: | ---: | ---: |
| macOS | 949 ms | 11.04 ms | 10.98 ms | 201 ms |
| Omarchy VM with RAM overlay | 16 ms | 2.28 ms | 2.07 ms | 168 ms |

Before any retirement, record real-session test results, verified fallback,
login and rollback, an inventory of existing power triggers, and seven days
of matched workload results. Keep personal settings and test data out of Git.
The original implementation plan below provides the remaining acceptance criteria.

## 0. Define and measure parity

Create a versioned checklist with one row per feature, platform, required permission, implementation, test, fallback and result. Compare against the installed versions, including shortcuts, accessibility, automation and behavior after login. Record each as verified, missing, unsupported or delegated to the OS. A delegated feature that requires the original app still counts as a dependency. Keep the machine-specific settings and test corpus outside Git.

- Inspect Amphetamine's session defaults and triggers through its UI. Use the read-only scripting dictionary for the active session when preference access is denied. Capture active session end conditions before any handover.
- Inventory Finder sidebar locations, extensions, Quick Actions, AppleScript callers, default handlers, file providers and network volumes. Audit the Switchblade host and third-party Reveal commands separately from the dotfiles plugin.
- Inventory Spotlight queries and callers including screenshot search, saved searches, Mail and cloud providers. Compare representative local files, unavailable cloud items, document contents, renamed screenshots and app actions.
- Measure baseline idle CPU, memory, energy, disk usage, indexing writes and cold/warm query latency on the same corpus. Proposed targets are under 100 ms for the 95th percentile of warm filename searches, under two seconds for local changes to appear, and no sustained polling at idle. Publish measured differences before switching defaults.

Add independent per-user switches for power, file operations and search. Keep old paths available during testing. Use the existing authenticated loopback API in core/service.blood. Validate payloads at execution, keep private data out of logs and never accept arbitrary shell commands. Run slow work off the request loop. No Node runtime or extra always-on process.

## 1. Power first

The session model in core/power.blood supports deadlines, triggers, one-shot conditions and command lifetimes. macOS has separate system and display modes. Switchblade's built-in macOS Keep Awake owns a separate display assertion in system_mac.m.

1. Model sessions in Blood with ID, owner, reason, scope, start, deadline and termination condition. Support indefinite, custom duration, until a time, app lifetime and download completion. Add extend, cancel, pause triggers, status, keyboard shortcuts, notifications and CLI automation. Define time zone, sleep, reboot and crash behavior. Never silently revive expired manual sessions.
2. Aggregate overlapping sessions into the minimum required assertions. Use IOKit on macOS and logind inhibitors plus a supported compositor or portal display inhibitor on Linux. Retain the tested command bridge until native adapters pass. Show which owner is still blocking sleep. Make the dotfiles command primary and route or hide the duplicate launcher toggle where supported.
3. Match the [Amphetamine feature list](https://apps.apple.com/us/app/amphetamine/id937984704) and installed settings. Cover power and battery thresholds, displays and mirroring, app focus, attached devices, audio, volumes, network and VPN conditions, idle time, CPU, schedules and combined triggers. Include drive keep-alive, session defaults and scripting. Prefer events with bounded sampling only where needed.
4. Test screen saver, lock, cursor movement and lid behavior separately on supported hardware. Keep security and thermal defaults intact. Mark unsupported behavior explicitly. An idle assertion alone does not prove closed-lid parity.

**Gate** Exercise concurrent sessions, stop one owner, unplug power, cross a battery threshold, sleep/wake, expire, crash, restart and log in again. Verify actual display and sleep behavior plus pmset assertions or Linux inhibitor state. Compare triggers without acquiring duplicate assertions for seven days. Resolve every mismatch before retirement.

**Cutover** Wait for the current session to end or reproduce its exact remaining conditions and verify the new assertion first. Quit Amphetamine and remove only its login entry. Preserve the app and settings. Roll back by restoring the original session and login preference before releasing Blood's assertion.

## 2. Files and Finder

Current core/files.blood supports scoped browsing, preview, copy path, editor launch and in-plugin Reveal. Reveal selects a file in its parent folder. It does not intercept requests from other apps.

1. Add keyboard navigation, history, favorites, recent locations, sort, hidden-file controls, tabs or multiple locations, multi-select, preview, Open With, information, permissions, tags, comments, aliases and saved searches. Preserve protected-path filtering. Use a companion Blood window if Switchblade cannot support drag and drop, multiple panes or accessible graphical views.
2. Implement mkdir, duplicate, rename including batches, copy, move, paste, archive, extract, Trash, restore and undo. Preview conflicts, track progress, support cancellation and journal recoverable operations. Recheck file identity and permissions at commit. Preserve extended attributes, ACLs, links and package boundaries. Verify cross-volume copies before deleting sources. Never silently overwrite or permanently delete.
3. Cover external disks, mount/eject, network shares, iCloud and other file providers, sync status, offline placeholders, sharing, AirDrop, Quick Look, Quick Actions, desktop icons and stacks. Test signed OS adapters for capabilities unavailable in the plugin. Avoid downloading placeholders during browsing or indexing.
4. Replace Finder scripting in bin/agent-exchange only after validating iCloud folder creation and visibility from a second device. Audit Switchblade Go destinations, hidden-file commands, external Reveal, desktop behavior, extensions and Open/Save integration. On Linux test file-manager D-Bus requests, portals, default handlers and Trash on each volume.

**Gate** Run destructive scenarios on disposable fixtures only. Include case-only renames, Unicode, symlink swaps, concurrent edits, disk full, disconnects, permission denial and crash recovery. Compare bytes and metadata after operations and undo. Verify keyboard-only and screen-reader use. Test real cloud and removable media separately.

**Cutover** Make Blood the primary file UI first. Keep Finder available for any remaining system callers. Only retire it if a supported configuration passes desktop, login, external Reveal and provider tests. Restore prior handlers, shortcuts and sidebar configuration to roll back. Do not suppress Finder with a kill loop.

## 3. Search and Spotlight

Switchblade already indexes files. Dotfiles uses bfd on demand for Projects and dotfiles. Switchblade's macOS screenshot_search.h uses MDQuery. A filename index cannot answer all metadata and content queries.

1. Benchmark the existing catalog and inspect plugin access. Reuse it where possible. If the SDK lacks access, prefer a narrow host API over duplicating its home scan. Keep bfd as the fallback and avoid a second full-disk crawler.
2. Replace screenshot lookup first. Track configured capture directories, capture metadata and timestamps without Spotlight. Test custom names, edits, moves, imports and false positives against the current results. Replace the host query or redirect the command. A new plugin page alone leaves the old dependency intact.
3. For missing capabilities, use Blood workers and a private, rebuildable SQLite full-text index after verifying FTS5 availability. Use FSEvents on macOS and inotify on Linux. Handle event loss with scoped reconciliation. Support filters, tags, dates, type, text extraction, OCR where permitted, ranking, saved queries, app launching and launcher utilities. Test app-specific providers separately.
4. Index only approved roots and formats. Exclude credentials, private data, caches and generated trees by default. Limit extraction time, size and concurrency. Avoid cloud hydration. Purge stale snippets on removal or permission loss and recheck access before showing results. Pause large rebuilds on battery or high load.

**Gate** Compare expected results and rankings on a fixed corpus and a week of representative queries. Require all designated essential hits, zero unauthorized results and recovery after renames, missed events, offline volumes and index corruption. Test other macOS clients on a disposable volume or test Mac before changing production indexing.

**Cutover** Switch launcher commands first. Trial narrow exclusions for redundant high-churn paths one at a time. Keep system indexing wherever clients depend on it. A Blood index cannot transparently serve arbitrary macOS metadata queries. Roll back by restoring recorded exclusions, enabling the original providers and verifying results after reindexing.

## 4. Release and evidence

- Extend tests/panels-test.zsh and Blood unit tests with deterministic clocks, event fixtures, denied access, cancellation, malformed requests and failure injection. Run bin/build-core and the panel suite for each phase.
- Test Linux service and filesystem behavior under Unkernel. Use real macOS hardware and graphical Linux sessions including Omarchy/Hyprland for display, power, portals, hotkeys, login and drag and drop. Record any untested platform as pending.
- Stage one change at a time. Verify restart, logout/login, rollback and a full week of normal use. Keep a per-platform dependency list and measured performance comparison. A workflow can become the default while full parity remains open. Leave the original service available until every dependency is resolved and rollback has been demonstrated.
