# Anomaly upstream maintenance plan

**Implementation update.** Start with the [current operator guide](dev-stack.md).
The original planning checklist below records proposed milestones. Its task
numbers and examples are historical. The shipped monitor uses Blood for
reference indexing and matching, a Node host with SQLite, and a Blood UI
dashboard. Thorn and Casket build the binaries. The dashboard replaces the
proposed Rune viewer. Official skill Markdown is staged for explicit approval.
A separate Python reference engine, dependency pin analysis, Tree-sitter
parsing and semantic ranking remain future work.

The first release ends at P1.5. It answers one question across enrolled projects:
which implementation decisions deserve another look after an upstream change?

For example, a project may maintain a custom Rune list because it needs variable
row heights. If an upstream example starts mentioning variable heights, surface
the local function, the changed example and the original constraint. Ask the
reviewer to compare keyboard focus, scroll position and rendering cost before
replacing anything. This is a synthetic test case, not a claim about Rune.

## Assign a task

Copy this prompt, substituting the task ID.

> Implement P1.0 from docs/upstream-maintenance.md. Read the local System Map
> if available, AGENTS.md and the relevant project guidance. Check Git status
> and verify the prerequisite tasks against the checkout. Work only on the
> assigned task and its tests. Use synthetic projects, temporary homes and
> local upstream fixtures. Keep bootstrap usable offline. Follow the shared
> contracts and safety rules below. Run the task checks and existing regressions.
> Mark the task complete only when its checks pass. Report changed files,
> commands, observed results, skipped checks, limitations and the next unblocked
> task. Leave an unmet prerequisite explicit. Do not publish, enable schedules,
> enroll real projects or change an installed skill.

Task IDs are stable across plan revisions. Follow dependencies in this order.

```text
P1.0 → P1.1 → P1.2 + P1.3 + P1.6 → P1.4 → P1.5
                     P1.6 → P1.7 (Linux packaging)
```

One integration owner merges each phase and checks its exit criteria. P1.2
and P1.3 can proceed independently after P1.1. Keep CLI wiring with the
integration owner when tasks overlap. Later phases depend on the preceding
phase unless an earlier starting point is specified.

## How the monitor uses Anomaly tools

Use the monitor itself as the first development project. The host reads local
Git history and owns private state. A small Blood program matches phrases in
normalized upstream changes. Package that same program with bpack for Linux CI.
Keep the packaged worker stateless so it needs neither Git credentials nor
access to enrolled repositories.

| Component | Assignment | Evidence required |
| --- | --- | --- |
| [Thorn](https://github.com/anomalyco/thorn) and [thorn-packages](https://github.com/anomalyco/thorn-packages) | Resolve development tools from a pinned registry checkout | Record registry SHA, platform, recipe revision and resolved sources |
| [Blood](https://github.com/anomalyco/blood) | Implement the matching worker | Compare native output with checked-in expected findings |
| [bpack](https://github.com/anomalyco/bpack) | Assemble a local Linux OCI image | Verify contents and run the worker with a separate OCI runtime |
| [PsychoScript](https://github.com/anomalyco/psychoscript) | Evaluate optional ranking rules over sanitized matches | No host capabilities, bounded execution, deterministic fallback |
| [Rune](https://github.com/anomalyco/rune) | Display findings from the versioned report | Headless evidence and decision-state tests |

### Mirror policy

Keep build inputs separate from repositories monitored for implementation
changes. Record each artifact's canonical source, upstream revision, mirror
revision, expected digest and license. Verify against an independently approved
lock before use. Reject mismatches and retain the last verified snapshot.

- Use [tree-sitter-blood](https://github.com/anomalyco/tree-sitter-blood) for
  generated parser sources in P3.2. Compare its grammar with Blood's
  `editors/tree-sitter` at the selected language revision and test compatibility.
  Treat parser updates as native code changes requiring review.
- Use [baku-upstream-mirror](https://github.com/anomalyco/baku-upstream-mirror)
  as a provenance example. Its Blender and OpenUSD archives serve Baku.
  Do not download them for this monitor.
- Use `THORN_REGISTRY` for a verified local checkout of the official registry.
  A registry snapshot alone does not cache compilers or source archives.
  Test offline operation with the required artifacts already available.

## Shared contracts

- Use Python 3.11+, SQLite and Git for host orchestration and Blood for matching in an optional
  development profile. Keep [install-core](../bin/install-core) usable with the built planner
  without Python, a compiler or network access.
- Track public policy in `config/stacks/anomaly.toml`. Allow only
  [Blood](https://github.com/anomalyco/blood),
  [Rune](https://github.com/anomalyco/rune) and
  [PsychoScript](https://github.com/anomalyco/psychoscript) initially.
  Configure the official HTTPS URL, branch and allowed evidence paths per
  repository. Separate the last observed commit from any project dependency pin.
- Store enrollment, cursors, cache and decisions under
  `~/.local/share/dev-stack/` with private permissions. Keep source, absolute
  paths, local identities and findings out of public dotfiles and remote requests.
  Read only enrolled Git roots and eligible tracked files. Exclude secrets,
  ignored files, generated output, submodules and symlinks. Treat upstream
  text and project manifests as data. Never run fetched scripts or hooks.
- Scans write only monitor state. Never edit projects, install dependencies,
  change pins, execute project builds or send code to a model. Each migration
  requires its own implementation task and verification.
- All reports support `--json` with a schema version, deterministic ordering,
  freshness and per-source errors. Exit 0 for successful scans with or without
  findings, 1 for incomplete scans and 2 for usage errors. Preserve the last
  good report with a visible stale flag on failure.

### Example project contract

An enrolled project can opt into tracked `.agents/upstream.toml` entries.
Support a private local equivalent keyed by project ID for third-party projects.

```toml
version = 1

[[watch]]
id = "variable-rows"
upstream = "rune"
implementation = "src/ui/list.rs"
symbol = "visible_rows"
reason = "Preserve focus while scrolling rows of different heights"
keywords = ["variable row height", "variable-height rows"]
review_when = "An upstream list supports variable heights and keyboard focus"
```

A finding includes project and watch IDs, relative file and symbol, rationale,
review condition, upstream repository, before and after SHAs, immutable evidence
link with path and line, matched phrase, confidence, state and suggested check.
Use a stable identity per project, watch and upstream capability. Fingerprint
the relevant evidence separately so unrelated upstream commits do not reopen
dismissed findings. A keyword match is a low-confidence lead.

## Phase 1 — Deliver a working cross-project report

- [ ] **P1.0 | Prove the public build path.** On Linux amd64, record exact
  tool and source pins in `config/stacks/anomaly-build.lock.json` after
  verifying a minimal Blood stdin/stdout program. Inspect the
  [registry recipe](https://github.com/anomalyco/thorn-packages/blob/dev/bpack/package.json)
  before installing. Its observed 0.1.0 delegate
  [documents private Blood access](https://github.com/anomalyco/bpack/tree/ff336377bf32cf382e479ee249d9a65304fa5a4d).
  If unchanged, test a reviewed public bpack commit in a disposable build
  directory using its [build script](https://github.com/anomalyco/bpack/blob/main/build.sh)
  and matching Blood toolchain. Verify `bpack --help` and record provenance.
  Report unavailable tools individually. P1.1 can proceed with fixtures after
  this investigation even if packaging is blocked.
- [ ] **P1.1 | CLI and fixtures.** After P1.0, extend `bin/dev-stack` with a
  `lib/dev_stack/` package, the registry and `tests/dev_stack/`. Implement
  `doctor` and versioned JSON output. Provide a fixture builder with two
  projects, three synthetic upstream Git histories and a controllable clock.
  Verify missing prerequisites produce actionable diagnostics and no writes
  to the real home. Add an offline CI job covering the new paths.
- [ ] **P1.2 | Enrollment and watchpoints.** Requires P1.1. Implement
  `enroll PATH`, `projects`, `unenroll ID` and watch validation. Preview
  enrollment changes unless `--apply` is given. Validate unique IDs, registry
  references, bounded literal keywords and relative paths. Test duplicate
  roots, traversal, symlink escapes, malformed TOML and missing targets.
  Removing enrollment must stop future reads without touching the project.
- [ ] **P1.3 | Upstream collector.** Requires P1.1. Fetch official refs
  into isolated bare caches. Use local remotes only via test injection.
  Record a first-run baseline without historical noise. Extract bounded
  added lines from docs, examples, source and migration notes with exact
  revision links. Handle offline operation, interrupted fetches, oversized
  diffs and rewritten history explicitly. Never advance past unprocessed
  evidence. Test that unchanged refs generate no new events.
- [ ] **P1.6 | Blood worker.** After P1.1, define versioned JSON lines for
  watch ID, normalized phrases, change ID and normalized added text. Return
  only matching IDs and phrase indexes in stable order. Keep Unicode case
  folding in the host. Implement in `tools/matcher/` with no filesystem or
  network access. Test empty inputs, malformed records, repeated phrases,
  Unicode and size limits. Compare with a small Python reference matcher.
  Use the reference when the binary is absent and expose the active engine
  in `doctor`. Treat malformed worker output as a failed scan.
- [ ] **P1.7 | Linux OCI package.** After P1.6 and a verified bpack build,
  stage only a static Linux amd64 matcher and a Dockerfile containing
  `FROM scratch`, `COPY matcher /matcher` and `ENTRYPOINT ["/matcher"]`.
  From this fresh staging directory run
  `bpack build -t matcher:local -o type=oci,dest=../matcher.tar .`.
  Inspect the archive for unexpected files and verify its manifest digests.
  In a separate Linux CI job load the archive into a compatible runtime and
  run P1.6 vectors over stdin with networking disabled and no host mounts.
  Compare with native results. Never push images. Report assembly and
  execution separately. A missing runner leaves packaging unverified.
- [ ] **P1.4 | Matching and decisions.** Requires P1.2, P1.3 and P1.6. Implement
  `scan [--project ID]`, `opportunities`, `explain ID`, `dismiss ID`,
  `defer ID --days N` and `resolve ID`. Match case-insensitive literal phrases
  only against changes from the declared upstream. Persist observations and
  per-watch progress transactionally so a filtered scan cannot consume another
  project's updates. Test retries, concurrent runs, deferral expiry, changed
  evidence and a missing implementation. Flag missing targets for review.
- [ ] **P1.5 | Release rehearsal.** Requires P1.4. Run the gate with both
  engines. Record P1.7 separately as an optional Linux deliverable. Document setup, example
  output, state recovery and removal. Add the following end-to-end scenario
  to CI. Separately smoke-test read-only access to each official source where
  permitted. Record any unverified live source before declaring it supported.

**Release gate.** Baseline two projects watching Rune. Add one matching Rune
change, one irrelevant change and the same phrase in Blood. Scan one project,
then both. Expect exactly two distinct Rune findings with working evidence
links. Repeat with zero duplicates. Dismiss one, defer the other and verify
unrelated commits leave both hidden. Advance the clock and verify only the
deferred item returns. Disconnect the remote and confirm the report stays
readable and visibly stale. Restore access, retry and verify both project
working trees are unchanged.

## Phase 2 — Automate refresh and teach agents what to watch

- [ ] **P2.1 | Agent guidance.** After P1.2, add a local
  `skills/anomaly-stack/SKILL.md` and link it from the
  [integration registry](../config/workstation/agent-integrations.md).
  Teach agents to check project findings on entry and propose a watchpoint
  when introducing a workaround. Test a new workaround and a duplicate.
- [ ] **P2.2 | Knowledge refresh.** After P1.5, cache official docs and skills
  by revision with source path, digest and compatibility notes. Stage upstream
  instruction changes for review. Keep approved skills active until promotion.
  Test rejected changes and rollback. Extend
  [refresh-system-map](../bin/refresh-system-map) with cached counts, freshness
  and a report command. Test absent, stale and corrupt state without networking.
- [ ] **P2.3 | Scheduling.** After P2.2, provide opt-in daily launchd and
  systemd user jobs plus a cloud task-start freshness check. Share a lock and
  retry policy. Document enable, disable and uninstall. Test missed runs,
  concurrent invocations and offline startup. Verify each native schedule on
  its own platform before claiming support.

**Exit** when a scheduled fixture change appears in the private map, approved
skills survive a failed sync and disabling the schedule leaves manual scans
working. No resident daemon or shell startup network requests are needed.

## Phase 3 — Find opportunities without existing watchpoints

- [ ] **P3.1 | Project inventory.** Index enrolled projects incrementally
  using Git blob IDs. Read Blood package and workspace declarations, Rune
  Cargo dependencies and lockfiles, and PsychoScript package manifests and
  locks. Keep unknown versions explicit. Test dirty files, monorepos, renamed
  files, exclusions and unchanged rescans.
- [ ] **P3.2 | Evidence-based matching.** Add symbol references, deprecation
  notices and candidate workaround detection. Start with literal references.
  Test the pinned Blood parser mirror on declarations, comments and strings. Enable it only if it improves precision over literal matching. Separate
  revision drift from implementation findings. Test one positive and one
  misleading near-match for each ecosystem.
- [ ] **P3.3 | Calibration.** Run a retrospective scan on a consenting pilot
  project. Have a reviewer label useful, irrelevant and uncertain suggestions.
  Report counts by rule, missed known examples and scan time. Keep noisy rules
  opt-in. Require human confirmation before persisting inferred watchpoints.

**Exit** when an existing implementation with no manifest produces a
reviewable finding and the report explains the evidence and uncertainty.

## Phase 4 — Review and optional native interfaces

- [ ] **P4.1 | Review packets.** Generate local, project-scoped agent tasks
  from selected findings. Include the pin, upstream evidence, behavioral
  constraints, regression tests and rollback steps. Require an explicit
  verdict of adopt, defer, dismiss or investigate. Test a rejected suggestion
  and a change unavailable at the project's current pin.
- [ ] **P4.2 | Optional ranking and display.** Test PsychoScript ranking
  in a resource-limited subprocess with a timeout. Preserve all findings on
  rule failure. Test a Rune viewer against the same report. Require parity
  with the CLI fixtures, a documented benefit and a fallback before adoption.
  Consider Agentd notifications only if scheduled reports prove insufficient.

**Exit** when a reviewer can take a finding through a decision and retain
its evidence without installing any native UI or enabling external services.

## Regression commands

Run from the dotfiles root. P1.1 introduces the Python test directory.
The three existing suites must continue to pass throughout.

```sh
set -eu
export TMPDIR="${TMPDIR:-/tmp}"
for suite in tests/*.zsh; do zsh "$suite"; done
python3 -m unittest discover -s tests/dev_stack -p 'test_*.py' -v
```

Report test counts and failures. A zero-test discovery or an unavailable
platform is not a pass.
