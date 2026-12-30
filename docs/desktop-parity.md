# Desktop service replacement plan

Use the resident Blood workstation service for state and policy, Switchblade for interaction, and small platform adapters for OS operations. Keep the CLI usable without the launcher. Ship each replacement independently. See [desktop usage](dev-stack.md#desktop-panels) for the implemented commands.

## Delivery and acceptance criteria

Use the checklist below as the
baseline and sections 0–4 as the detailed acceptance criteria. Track the exact
build and platform for every result. Keep personal settings and traces outside Git.

### 1. Establish a repeatable comparison

- Verify the macOS private-file checks against the reviewed head. Verify installation, upgrade,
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

- Exercise each panel and inline search, including denied permissions, unavailable
  service, stale selections and cancellation. Test keyboard-only and assistive
  access. Exercise the on-demand macOS Files window for
  gestures, accessibility and multi-location navigation.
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

## Release checklist v4

**Keep Amphetamine, Finder and Spotlight enabled.** These checks cover
extension 0.9.0 in isolated profiles. The terminal and native fallbacks
remain usable independently.

| Capability | Verified with | Limits and fallback |
| --- | --- | --- |
| Managed launcher | macOS and Omarchy: 19 panels, authenticated service, cold start, reuse, empty native index through rescan, routing and rollback | Keep the terminal commands available. Test real shortcuts, login, native graphics and third-party extensions separately. |
| Power sessions | macOS assertions, bounded comparisons and command release; Omarchy logind, ScreenSaver D-Bus and nonzero command exit; synthetic overlap and owner-loss tests | Keep Amphetamine. Exercise lid, lock, display, battery, peripherals and actual sleep/wake on hardware. Historical counters without timestamps cannot demonstrate continuous coverage. |
| Drive activity | macOS simulated mount, cancellation, expiry and feature revocation | The foreground reader has strict USB HFS+ requirements. No physical drive result or guarantee of disk activity. |
| Files | Disposable files and folders, batch rename, case-only APFS rename, notes, single-member ZIP, transfer fault injection and undo | Keep Finder for providers, sharing extensions, unsupported metadata, network volumes and desktop behavior. Large folder trees and cross-volume folder moves remain limited. |
| Transfer and Trash | Separate APFS volumes and Linux tmpfs: regular-file move and undo with 64 bytes and 20 MiB + 1 byte. Real macOS Trash and Omarchy GIO restore | Test existing ACLs and provider-specific restore workflows first. Check retained source and destination data before any cleanup. |
| Reveal and navigation | Authenticated Unicode handoff, expiry, revocation and replay rejection; Omarchy FileManager1 items, folders and denial; offscreen AppKit tabs, drops and accessible labels | Keep existing file manager registrations. Test live VoiceOver, cross-app dragging, URLs, Quick Look, sidebar and AppleScript callers. |
| Search | Approved SQLite scopes, access checks, labels, native tag grants, saved searches, source and document modes, OCR downgrade, application lookup, watcher recovery and ranking fixtures | Keep Spotlight. Check Mail, saved searches, cloud providers, screenshot shortcuts, third-party clients and long offline intervals. |
| Rollback | Separate feature switches, failed plugin activation, settings restoration and guest systemd removal/reinstall | Restore the prior host, matching plugin, service and checkout in a separate login test. Test reboot and login before changing any default. |

### Integration evidence

Each build resolves the current stable Switchblade release. We verified
**v0.1.20** ([`c965d63`](https://github.com/anomalyco/switchblade/commit/c965d63343dcf76cd9dd92de07166436193af330))
on Apple Silicon and Omarchy ARM64. The host and plugin SDK used Blood
0.0.28; the workstation kept its separate Blood 0.0.26 pin. The macOS
host passed signature and notarization checks. The
[Omarchy 4.6.3 ARM64 image](https://github.com/omacom/omarchy/releases/tag/v4.6.3)
ran under Apple Virtualization with Hyprland 0.57.2, software Vulkan and
a volatile overlay. Both launcher and extension were built in that guest.
All 47 workstation suites and 33 native host suites passed there. The
Linux SDK run covered 3,165 tests across 311 files. Three groups passed
on rerun with fresh compiler caches after memory pressure. All 12 extension
tests passed on macOS and Linux. The platform builds produced different
WebAssembly bytes with matching import and export signatures.
See [fresh builds and archive recovery](omarchy-mac.md#build-switchblade-on-arm64-linux).

- Both hosts rendered 19 panel commands and the 20-tile System grid with
  zero layout warnings. [Apps, Review and System](dev-stack.md#dashboard-and-widgets)
  appeared on a fresh pairing. Routing, upgrading and rolling back preserved
  custom order and disabled cards. After a rescan, the managed launcher's
  native file index still contained zero entries.
- In Hyprland, keyboard navigation opened all three home destinations.
  Filtering System to Power opened the active session. Switching panels
  from an empty result list showed the new destination. We pinned, edited,
  completed, reopened and deleted sample tasks, including cancellation of
  a deletion. An offline task survived service recovery. Tab opened chat
  from an empty search without submitting a prompt.
- The optional Power card showed **System awake** during a real logind hold
  and **No hold** after release. File index and Power displayed **Paused**
  when disabled and **Check service** while disconnected.
- We entered synthetic filenames in Root and Files. Partial matches showed
  size, date and path. For an exact match, an existing text grant allowed
  an excerpt. With filename access alone we tested a one-time read. Moving
  the selection replaced the excerpt. Disabling search or removing the
  location blocked the old selection. The live ISO gives overlay folders
  and files different device IDs. We verified that the catalog skipped
  those files, then used a private tmpfs for the single-volume tests.
- Real hosts exercised three extension pins and restoration of prior settings.
  The Linux catalog provided one duplicate command (Search Files); macOS
  also provided Search Screenshots and Keep Awake. Hiding affects root
  results only. The built-in macOS screenshot command still queries Spotlight.
  The wrapper checks exact extension IDs and types before and after dispatch.
  The upstream `run` command can fall back to ranked search, so do not change
  the extension registry during dispatch.
- Debian ARM64 under Unkernel exercises the CLI and service with a separate
  Omarchy profile pass. This is a configuration check. The live Omarchy VM
  also verified window focus, portals, display inhibition, feature restoration
  and the graphical launcher. Neither guest establishes native Apple hardware
  compatibility.
- On macOS, forcing service activation to fail restored the prior plugin and
  receipt. Reapplying the same validated upgrade succeeded. The Trash check
  preserved inode, name, bytes, mode and an extended attribute. APFS and
  tmpfs tests checked both retained copies and undo to the original inode.
- Run `bin/build-core`, then `bin/build-switchblade` in a disposable checkout.
  Run `zsh` on the individual suites in `tests/`. `WORKSPACE_APPKIT_TEST=1
  zsh tests/window-test.zsh` exercises offscreen UI on macOS. Use
  `python3 -I tests/reveal-service.py --isolated` on a Mac with the
  production port occupied. In a graphical test login run `python3 -I
  tests/launcher-routing.py ABSOLUTE_HOST_EXECUTABLE` with a short,
  private `TMPDIR`. The two explicit roots in this test contain synthetic
  data. The managed startup phase requires zero native file entries.
- `python3 -I tests/transfer-volumes.py --disposable-apfs` mounts a temporary
  disk image on macOS. Use `--guest-tmpfs` only in a disposable Linux guest
  with noninteractive mount permission. Both tests operate in private homes.
  On recovery failure, inspect the reported directory before cleanup.

### Performance and consent

`python3 -I tests/benchmark-search.py` measures a 500-file synthetic text
corpus, including process startup. The event test changes one file in a
separate scope. `python3 -I tests/search-quality.py` checks recall and
ranking; the fixture returned all 30 essential hits and 15 relevant top-five
results across three queries. Repeat on the target machine under comparable
load before relying on these point measurements.

| Platform | Initial index | Warm filename p95 | Warm text p95 | Change visible |
| --- | ---: | ---: | ---: | ---: |
| macOS, two runs | 347–350 ms | 16.60–17.43 ms | 17.02–17.36 ms | 357 ms |
| Omarchy VM with RAM overlay | 291 ms | 16.98 ms | 17.38 ms | 189 ms |

A separate macOS test issued 24 rounds of four concurrent requests:
summary, file count, power state and dashboard. The service used 0.12 CPU
seconds over 96 requests. Endpoint p95 ranged from 21.01 to 36.52 ms.
During the following idle minute the service measured 0.0% CPU and
answered all four requests again. This excludes the launcher and child
processes.

Limit the current evaluation to filenames in `dotfiles/core` and
`dotfiles/docs`. Exclude hidden and generated paths. Use disposable data
for extended content, native tags, OCR, wider walks and file operations.
Ordinary filename queries no longer walk Projects when the index is missing.
Search refreshes can defer under load. Check for gaps after wake.

Keep CPU measurements and inventories local. Separate OpenCode's native
process, CLI, browser renderer and GPU from cloud daemons and Spotlight.
Record whether the window was active, visible or actually hidden. A renderer
exiting and a subsequent CPU drop establish a correlation only. File
Provider's pending indexing counts do not measure sync transfers. Compare
passive observations separately from diagnostics, which can produce their
own errors. Do not infer a provider outage, move data or reset a provider
from these counts.

### Cutover and recovery

1. Record the prior versions, owner, shortcuts and service configuration
   privately. Verify the terminal fallback and an independent backup.
2. Use `workspace health --dependencies`, `workspace health --rollback`
   and the [managed launcher checks](dev-stack.md#managed-launcher). A
   registration or an available executable alone does not prove the action.
3. Run a separate seven-day trial for each candidate on representative
   workloads. Investigate missing observations and differences. Preserve
   the original power deadline. Never infer uninterrupted coverage from
   the total number of matches.
4. On a failure, stop new work with `workspace feature NAME off` (`files`,
   `search` or `power`). Stop watchers and explicitly end unwanted leases;
   pausing does not cancel existing work. Restore settings with the original
   routing preview digest, or review them manually after a native save.
   Keep both sides of any pending transfer. Restore the prior executable,
   plugin and service from the same private backup, verify CLI health, then
   use `workspace feature NAME on` only after addressing the failure.

The sections below describe remaining acceptance criteria.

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

Files supports scoped browsing, preview, copy path and editor launch.
Reveal selects an item in its parent folder. The optional Linux
FileManager1 adapter accepts requests from desktop clients. On macOS,
other apps can still send Reveal requests directly to Finder.

1. Add keyboard navigation, history, favorites, recent locations, sort, hidden-file controls, tabs or multiple locations, multi-select, preview, Open With, information, permissions, tags, comments, aliases and saved searches. Preserve protected-path filtering. Use a companion Blood window if Switchblade cannot support drag and drop, multiple panes or accessible graphical views.
2. Implement mkdir, duplicate, rename including batches, copy, move, paste, archive, extract, Trash, restore and undo. Preview conflicts, track progress, support cancellation and journal recoverable operations. Recheck file identity and permissions at commit. Preserve extended attributes, ACLs, links and package boundaries. Verify cross-volume copies before deleting sources. Never silently overwrite or permanently delete.
3. Cover external disks, mount/eject, network shares, iCloud and other file providers, sync status, offline placeholders, sharing, AirDrop, Quick Look, Quick Actions, desktop icons and stacks. Test signed OS adapters for capabilities unavailable in the plugin. Avoid downloading placeholders during browsing or indexing.
4. Replace Finder scripting in bin/agent-exchange only after validating iCloud folder creation and visibility from a second device. Audit Switchblade Go destinations, hidden-file commands, external Reveal, desktop behavior, extensions and Open/Save integration. On Linux test file-manager D-Bus requests, portals, default handlers and Trash on each volume.

**Gate** Run destructive scenarios on disposable fixtures only. Include case-only renames, Unicode, symlink swaps, concurrent edits, disk full, disconnects, permission denial and crash recovery. Compare bytes and metadata after operations and undo. Verify keyboard-only and screen-reader use. Test real cloud and removable media separately.

**Cutover** Make Blood the primary file UI first. Keep Finder available for any remaining system callers. Only retire it if a supported configuration passes desktop, login, external Reveal and provider tests. Restore prior handlers, shortcuts and sidebar configuration to roll back. Do not suppress Finder with a kill loop.

## 3. Search and Spotlight

Managed Switchblade keeps its native index empty. Files queries use the
enrolled Blood catalog. Only an explicit `walk:TERM` requests a recursive
search of Projects and dotfiles with `bfd`, `fdfind` or `fd`. Dotfiles
Screenshots searches enrolled locations. Switchblade's built-in macOS
screenshot command uses `MDQuery` and still depends on Spotlight.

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
