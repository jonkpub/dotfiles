# Desktop service replacement plan

Use the resident Blood workstation service for state and policy, Switchblade for interaction, and small platform adapters for OS operations. Keep the CLI usable without the launcher. Ship each replacement independently. See [desktop usage](dev-stack.md#desktop-panels) for the implemented commands.

## Release checklist v1

**Retirement blocked for all three services.** The following records implementation
and test coverage for Switchblade extension 0.4.0. There is no automatic cutover.
A passing fixture covers only the stated behavior.

| Capability | macOS | Debian ARM64 VM | Omarchy ARM64 live VM | Remaining evidence |
| --- | --- | --- | --- | --- |
| Plugin and local service | 15 live panels loaded, three views rendered | Service and CLI | 15 panels on live Hyprland and systemd | Interactive shortcuts and native GPU |
| Manual and overlapping sessions | IOKit assertions and release verified | Mock inhibitor | Real logind acquire and release, overlap fixture | Physical sleep, display and crash behavior |
| Combined power triggers | Parser, timers and selected transitions | Fixture | Fixture | Power source, peripherals, network, idle, audio, lid and lock |
| File copy, move, rename, clipboard and gzip | Disposable files | Disposable files | Disposable files | Populated folders, multi-select, cross-volume and broader ACL coverage |
| Private Trash and undo | Collision and stale source tests | Same tests | Same tests | System Trash integration and full crash recovery |
| Desktop and provider workflows | Finder fallback | Pending | Pending | Drag and drop, tabs, desktop icons, network, iCloud, sharing, extensions |
| Scoped file and content search | SQLite FTS5 | SQLite FTS5 | SQLite FTS5 | Full metadata, ranking, saved searches and system clients |
| Watcher changes and deletions | FSEvents | inotify | inotify | Event loss, sustained load, offline volumes and battery policy |
| PDF text and image extraction | PDFKit and Vision | Poppler and Tesseract | Poppler and Tesseract | Scanned PDFs, other languages and more formats |
| Screenshot lookup | Standalone command | Filename fixture | Captured desktop PNG | Built-in command and other Spotlight users still need testing |
| Feature switches | Tested | Tested | Tested | Full service rollback and login on each OS |

### Omarchy desktop verification

The [Omarchy 4.6.3 ARM64 release](https://github.com/omacom/omarchy/releases/tag/v4.6.3)
booted on Apple Virtualization with the official kernel and Try desktop layers,
software rendering, a RAM overlay and a test initramfs hook. The ISO was
SHA-256 verified and read-only. The live image lacked Zsh and Clang. A second run installed the guest's
Omarchy packages, built from source with Linux ARM64 Blood 0.0.26 and
passed all 17 Blood tests and seven desktop suites. The manual setup used
`--no-sync` with cached dependencies. Online bootstrap and bare-metal Mac
hardware remain unverified. See [Omarchy on a Mac](omarchy-mac.md).
In a separate ARM64 VM run, Switchblade and its plugin built from source.
All 15 commands were found and opened in the hidden launcher with plugin
rows and no reported layout warnings. Demo rendering and seven motion checks
passed. The upstream suite passed 2,623 tests across eight batches including
reruns with ARM64 updater fixtures, an isolated clipboard and Noto Sans.
The helper reproduced the launcher and plugin byte-for-byte using cached
upstream downloads. Archive installation and repeat-install protection passed.
These checks cover panel loading. Individual actions, visible window
behavior and physical hardware still require separate testing.

Hyprland 0.57.2 rejected the old dispatcher. The updated Blood service switched
workspaces and returned, and moved focus between two Foot windows through its
loopback API. The same API acquired and released a systemd sleep and idle
inhibitor. The guest also indexed and found a real grim screenshot. Service
restart and removal passed. The VM was powered off after testing.

The fileops, parity, search, search-watch, search-documents, panels and power
suites passed in the guest. The panel and power suites still use fixtures for
specific command paths. The live checks above were separate from those fixtures.

The updated macOS build passed 18 Blood tests. Switchblade v0.1.7 loaded
all 15 panels using the live service. This verifies rows and layout, not
every action. Timed overlapping power assertions were released independently.
The Debian ARM64 guest passed eight desktop suites and Git/SQLite checks.
Its second run used a simulated Omarchy profile. Run `bin/build-core`, `bin/build-switchblade`
and the suites in `tests/` on a disposable checkout to repeat. Linux test
dependencies are listed in the core bootstrap workflow.

A synthetic macOS smoke benchmark with 85 text files and 20 warm queries
measured 21.1 ms p95 for filenames and 19.8 ms for text, including process
startup. The initial text index took 182 ms. These numbers do not measure
system-wide performance, energy or a normal week of use.

Before any retirement, record real-session test results, verified fallback,
login and rollback, an inventory of existing power triggers, and seven days
of matched workload results. Keep personal settings and test data out of Git.
The original implementation plan below provides the remaining acceptance criteria.

## 0. Define and measure parity

Create a versioned checklist with one row per feature, platform, required permission, implementation, test, fallback and result. Compare against the installed versions, including shortcuts, accessibility, automation and behavior after login. Record each as verified, missing, unsupported or delegated to the OS. A delegated feature that requires the original app still counts as a dependency. Keep the machine-specific settings and test corpus outside Git.

- Inspect Amphetamine's session defaults and triggers through its UI. Preference file access was denied. Capture active session end conditions before any handover.
- Inventory Finder sidebar locations, extensions, Quick Actions, AppleScript callers, default handlers, file providers and network volumes. Audit the Switchblade host and third-party Reveal commands separately from the dotfiles plugin.
- Inventory Spotlight queries and callers including screenshot search, saved searches, Mail and cloud providers. Compare representative local files, unavailable cloud items, document contents, renamed screenshots and app actions.
- Measure baseline idle CPU, memory, energy, disk usage, indexing writes and cold/warm query latency on the same corpus. Proposed targets are under 100 ms for the 95th percentile of warm filename searches, under two seconds for local changes to appear, and no sustained polling at idle. Publish measured differences before switching defaults.

Add independent per-user switches for power, file operations and search. Keep old paths available during testing. Use the existing authenticated loopback API in core/service.blood. Validate payloads at execution, keep private data out of logs and never accept arbitrary shell commands. Run slow work off the request loop. No Node runtime or extra always-on process.

## 1. Power first

Current code in core/workbench.blood and bin/workspace-host supports four durations. macOS has separate system and display modes. Switchblade's built-in macOS Keep Awake owns a separate display assertion in system_mac.m.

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
