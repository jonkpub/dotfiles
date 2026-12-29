# Thin workstation storage (stage one)

This is the **design and read-only diagnostic stage**, not a new installer or
garbage collector. The existing desktop, headless and agent setup commands
still run the current stable Node/Thorn/Blood planner and use the checkout's
ignored build directories. No existing config, installed toolchain, service,
scheduled job, or provider bridge is changed by these diagnostics.

```sh
workspace storage plan
workspace storage status --profile headless --json
workspace cache status
workspace cache gc --plan --json
```

The last command deliberately has no apply mode. It reports usage and holds;
it does not approve deleting anything. Preview reports the proposed roots,
actual allocated and logical bytes for named existing managed/legacy trees,
estimated tracked source and Git object bytes, and the proposed profile
budgets. It does not create paths, read private file contents, discover
unrelated projects, inspect user-managed language stores, or contact a
remote. Untrusted ownership, directory ACLs, symlinks, hardlinks, special files,
different filesystems, changing entries and bounded scan limits are held.
Regular-file ACLs are not checked for deletion in this metadata-only stage;
there are no deletion candidates. A partial inventory never claims free
capacity or reclaimable bytes. APFS
snapshots/clones and compression can affect actual disk reclamation.

## Future path contract

Keep `~/dotfiles` as the small provider-neutral source of truth (.agent,
AGENTS.md, adapters, recipes, locks and tests). A normal installation should
eventually leave no generated `.build`, `core/.blood`, `dashboard/.blood`
or `node_modules` trees in the checkout. The tracked source ratchet is 5 MiB;
the current checkout target including Git history is 20 MiB (advisory, never
rewrite or prune user Git history to satisfy it). Current stable source is
about 1.76 MiB; the observed Mac checkout's ignored outputs were much larger.

| Role | Proposed location |
| --- | --- |
| Installed code and tools | `~/.local/opt/workstation/` |
| Shared managed compiler | `toolchains/TOOL/VERSION/OS-ARCH-ABI/ARCHIVE_SHA256/` under install |
| Immutable runtime generation | `generations/GENERATION_SHA256/` under install |
| Activation/rollback records | `active.json`, `previous.json` under install |
| Stable launcher | `launcher` under install, managed `~/.local/bin/workspace` entry |
| Managed rebuildable cache, Linux | `${XDG_CACHE_HOME:-~/.cache}/workstation` (below canonical HOME) |
| Managed rebuildable cache, macOS | `~/Library/Caches/org.jonkpub.workstation` |
| Isolated build stages | `scratch/LEASE_ID/` under managed cache, separately budgeted |
| Future managed receipts/log state | `~/.local/state/workstation/`, separate from cache |
| Existing private data, unchanged | `~/.local/share/workstation/`, `~/.local/share/dev-stack/` |

The first installed generation will package the stable planner/CLI scripts,
native planner and required locked Node runtime dependencies, not depend on
mutable checkout builds. Keep source root and runtime root distinct: an
explicit checked source-root reference is for source management, scans or
sync, not executing mutable checkout code on service startup. Existing
regular user files/links are not overwritten. A later activation uses an
atomic ownership-checked record and validates the launcher and generation.

Reuse compatible **user-managed** tools when the exact required version,
platform/ABI and executable identity are verified. Otherwise install one
verified workstation-owned version per tool/version/platform/archive hash,
shared across worktrees. Keep Cargo's existing user store, Rustup, Homebrew,
system packages and other project caches out of the controlled store;
never move or garbage-collect them to make a size report look smaller.
For an owned fallback, installed Rustup toolchains are separate from
rebuildable Cargo registries/downloads, and per-project target directories
use managed scratch or cache with a distinct build-input key.

Use Blood's supported `BLOOD_CACHE_DIR` and explicit `--db` outside checkout;
cache package objects separately from input-keyed compiler databases.
The managed namespace plan includes downloads, blood/pkg, blood/db,
thorn, cargo, npm, bpack and scratch. Confirm actual supported Thorn/Casket
cache configuration before relocating it; do not invent environment
variables or redirect paths with symlinks. Pin build keys to source/lock,
platform, compiler, recipe and flags. An installed generation references
shared toolchains instead of copying them. Existing optional Bleed and
Transfuse paths and opt-ins are unchanged; later separate verified build
stages may reuse compatible pinned compiler versions without enabling either
app or any MCP automatically.

## Generation receipt v1

[`storage-receipt.schema.json`](../config/workstation/storage-receipt.schema.json)
defines a source commit and tree, supported platform tuple, input digests,
managed archive or verified external executable identities, and installed
relative output paths, SHA-256, sizes and modes. No private path, key,
credential or log contents belong in a receipt. The generation identifier
is SHA-256 of ASCII, sorted, compact JSON of all fields except `generation`
(`json.dumps(..., sort_keys=True, separators=(",", ":"), ensure_ascii=True)`).
The Python validator also checks exact fields, unique paths/tool identities,
component restrictions, and the identifier. A valid receipt is **not** proof
that files or a third-party executable were authenticated: later setup must
verify actual bytes, permissions, platform and expected source before
publication. Machine-local external path resolution and leases will use
separate private receipts.

## Proposed quota and cleanup policy

| Profile | Mutable cache | Installed core/toolchain budget | Build scratch lease default |
| --- | ---: | ---: | ---: |
| Desktop | 1 GiB | 2 GiB | 2 GiB |
| Headless / agent | 512 MiB | 1.5 GiB | 2 GiB |

These are **targets reported by stage one, not enforced yet**. Future setup
must reserve measured/estimated capacity before writes, enforce aggregate
managed-cache admission, evict only verified unreferenced least-recently-used
objects, and remeasure and enforce the budget after each operation. Keep the
active generation and one previous generation; retain other toolchains only
for explicit version pins, generation references or active leases. No
infinite version accumulation or duplicated compressed archives unless an
explicit offline pin fits the budget. Separately budget optional builds
(e.g. full Bleed may request a bounded 6 GiB build lease) and fail before
writing if space cannot be reserved; larger budgets require explicit choice.
Never delete active data or silently exceed limits to satisfy setup.

Owned cache GC uses protected generation references, verified receipts,
boot/process identity leases, a lock, descriptor-relative operations,
canonical paths and no-follow checks. Unknown files, other principals'
files, symlinks/hardlinks, changed entries, active builds, and private app
or service state are not eviction candidates. A managed wrapper must limit
or abort bounded third-party build stages and recheck size before reporting
success; without filesystem quotas there may be a transient write race.
Do not alter the user's disk partitions or claim OS-level hard quota
enforcement that is not present.

## Review and migration sequence

1. **Stage one (this change):** resolver, manifest schema, read-only plan,
   size and ignored-artifact ratchets. No switches, new services,
   automatic cleanup or installation.
2. Migrate the stable Node/Thorn/Blood toolchain and host builds behind the
   contract, reusing exact compatible external tools where appropriate.
   Package installed dependencies and test actual setup without checkout
   build trees. Implement reservations, ownership receipts and bounded GC.
3. Publish a new generation beside the active legacy installation with
   explicit plan/apply and rollback. Verify fresh-home integration twice,
   CLI parity, state preservation and independent startup, then explicitly
   cut over the stable launcher. Keep the old build while any process or
   user pin still references it. Only after rollback health passes offer
   scoped removal of proven unused legacy outputs.
4. The separately reviewed Switchblade/resident Blood work is not part of
   the current stable stack or this change. If it merges independently,
   adapt its existing launchd/systemd service to the immutable generation;
   retain authenticated loopback API, paired plugin, service key, private
   state and power/lease journals. Stop/start only after health and journal
   checks and retain the old generation for rollback. Do not fold in an
   unreviewed recovery branch.

Keep provider-neutral .agent and AGENTS policy, existing stable branch names,
feature branches from dev, reviewed squash merges into dev and separate stable
promotion. Cross-platform tests must cover current stable Linux glibc x86-64
headless/agent and Mac ARM64 (native Thorn requires macOS 26+), host desktop
and two-checkout compiler reuse; unsupported platforms fail before writes.
Future ARM64 Linux support requires its own reviewed release and tests.
Test hostile paths/ACLs, concurrent reservations, stale leases, corrupt
archives, interrupted publication, missing dependencies, rollback, unchanged
private state and absence of repo-generated output. This stage's fixtures
exercise only the read-only contract and schema, not actual installs, runtime
relocation, service restart or quota enforcement.
