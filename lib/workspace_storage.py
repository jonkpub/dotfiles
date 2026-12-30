#!/usr/bin/env python3
"""Stage-one storage contract: resolve, validate and inspect; never mutate."""
import argparse
from dataclasses import asdict, dataclass
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import selectors
import signal
import stat
import subprocess
import sys
import time

# Never resolve this module or import the path-walking backend on Darwin.
# The public shell entrypoint provides a builtin-only lexical report there.
private = None
if sys.platform.startswith("linux"):
    sys.path.insert(0, os.path.dirname(__file__))
    import private_files as private

MIB = 1024**2
GIB = 1024**3
MAX_ENTRIES = 200_000
SCAN_SECONDS = 5
MAX_DEPTH = 64
LOCAL_FS = {"ext2", "ext3", "ext4", "xfs", "btrfs", "tmpfs", "ramfs",
            "overlay", "zfs", "f2fs", "bcachefs"}
SOURCE_LIMIT = 5 * MIB
CHECKOUT_TARGET = 20 * MIB
CAPS = {
    "desktop": {"cache": GIB, "installed": 2 * GIB, "scratch": 2 * GIB},
    "headless": {"cache": 512 * MIB, "installed": 1536 * MIB, "scratch": 2 * GIB},
    "agent": {"cache": 512 * MIB, "installed": 1536 * MIB, "scratch": 2 * GIB},
}
LEGACY = (".build", "core/.blood", "dashboard/.blood", "node_modules")
CACHE_NAMESPACES = ("downloads", "blood/pkg", "blood/db", "thorn", "cargo",
                    "npm", "bpack", "scratch")
HEX = re.compile(r"[0-9a-f]{64}\Z")
GIT_HEX = re.compile(r"[0-9a-f]{40}\Z")
COMPONENT = re.compile(r"[A-Za-z0-9][A-Za-z0-9._+-]{0,95}\Z")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def canonical(path, *, existing=False, anchor=None, mounts=None):
    # POSIX lexical validation plus no-follow traversal of admitted Linux
    # directories. Do not resolve a symlink even to discover its destination.
    raw = os.fspath(path)
    private.parts(raw)
    p = Path(raw)
    require(str(p) == raw, "expected a canonical absolute path")
    root_mount = admitted_mount(p, anchor or p, mounts if mounts is not None else mount_table())
    try:
        with private.directory(raw, missing=not existing) as fd:
            if fd is not None:
                require(mount_id(fd) == root_mount, "directory mount changed")
    except OSError:
        raise ValueError("unsafe or inaccessible directory held") from None
    return p


def under(path, parent):
    return path == parent or parent in path.parents


@dataclass(frozen=True)
class Layout:
    source: Path
    home: Path
    install: Path
    toolchains: Path
    generations: Path
    active: Path
    previous: Path
    launcher: Path
    command: Path
    cache: Path
    scratch: Path
    state: Path
    legacy_service_data: Path
    legacy_sync_data: Path

    def json(self):
        return {key: str(value) for key, value in asdict(self).items()}


def resolve(source, home, system, xdg_cache=None):
    require(system == "Linux" and private is not None,
            "non-Linux filesystem scan held; use lexical Darwin workspace plan")
    mounts = mount_table()
    source = canonical(source, existing=True, mounts=mounts)
    home = canonical(home, existing=True, mounts=mounts)
    def proposed(path):
        return canonical(path, anchor=home, mounts=mounts)
    install = proposed(home / ".local/opt/workstation")
    parent = proposed(xdg_cache or home / ".cache")
    cache = proposed(parent / "workstation")
    state = proposed(home / ".local/state/workstation")
    data = proposed(home / ".local/share/workstation")
    sync = proposed(home / ".local/share/dev-stack")
    roots = (source, install, cache, state, data, sync)
    for index, left in enumerate(roots):
        for right in roots[index + 1:]:
            require(not under(left, right) and not under(right, left),
                    "source, install, cache and private data roots must not overlap")
    return Layout(source, home, install, install / "toolchains",
                  install / "generations", install / "active.json",
                  install / "previous.json", install / "launcher",
                  home / ".local/bin/workspace", cache, cache / "scratch",
                  state, data, sync)


def platform_info():
    system, machine = platform.system(), platform.machine()
    libc, _ = platform.libc_ver()
    if system == "Darwin":
        mac_major = platform.mac_ver()[0].split(".")[0]
        return {"os": "darwin", "arch": machine, "abi": "darwin",
                "supported": machine == "arm64" and mac_major.isdigit() and int(mac_major) >= 26,
                "note": "native Thorn requires macOS 26+; no new installer behavior"}
    return {"os": system.lower(), "arch": machine, "abi": libc or "unknown",
            "supported": system == "Linux" and machine == "x86_64" and libc == "glibc",
            "note": "stable headless is glibc Linux x86-64; other hosts not admitted"}


def exact_fields(value, fields, name):
    require(type(value) is dict and set(value) == set(fields), f"invalid {name} fields")


def component(value):
    require(isinstance(value, str) and COMPONENT.fullmatch(value) is not None
            and value not in (".", ".."), "invalid receipt path component")
    return value


def digest(value, pattern=HEX):
    require(isinstance(value, str) and pattern.fullmatch(value) is not None,
            "invalid receipt digest")
    return value


def relative(value):
    require(isinstance(value, str) and len(value) <= 512, "invalid receipt path")
    require(value and not value.startswith("/") and "\\" not in value,
            "receipt paths must be relative")
    for item in value.split("/"):
        require(item not in ("", ".", "..") and len(item) <= 128
                and re.fullmatch(r"[A-Za-z0-9._+ -]+", item)
                and item == item.strip(), "invalid receipt path component")
        lowered = item.lower()
        require(lowered not in (".git", ".env", "key", "credentials", "session.json", "handoff.json")
                and not lowered.startswith((".env.", "id_rsa", "id_ed25519"))
                and not lowered.endswith((".pem", ".key", ".p12", ".mobileprovision")),
                "private path forbidden in a generation receipt")
    return value


def independent_paths(paths):
    normalized = sorted(relative(p).casefold().split("/") for p in paths)
    for left, right in zip(normalized, normalized[1:]):
        require(right[:len(left)] != left, "receipt path alias or ancestor collision")


def manifest_id(receipt):
    """Generation identity ignores only its own ID, not build or lock inputs."""
    payload = {k: v for k, v in receipt.items() if k != "generation"}
    raw = json.dumps(payload, sort_keys=True, separators=(",", ":"),
                     ensure_ascii=True).encode("ascii")
    return hashlib.sha256(raw).hexdigest()


def validate_receipt(receipt):
    """Strict proposed generation manifest; schema v1, no paths or secrets."""
    exact_fields(receipt, ("schema", "generation", "source", "platform",
                           "inputs", "toolchains", "outputs"), "receipt")
    require(type(receipt["schema"]) is int and receipt["schema"] == 1,
            "unsupported receipt schema")
    digest(receipt["generation"])
    src = receipt["source"]
    exact_fields(src, ("commit", "tree"), "source")
    digest(src["commit"], GIT_HEX)
    digest(src["tree"], GIT_HEX)
    plat = receipt["platform"]
    exact_fields(plat, ("os", "arch", "abi"), "platform")
    require((plat["os"], plat["arch"], plat["abi"]) in
            (("darwin", "arm64", "darwin"), ("linux", "x86_64", "glibc")),
            "unsupported receipt platform")
    inputs = receipt["inputs"]
    require(type(inputs) is dict and 1 <= len(inputs) <= 128, "invalid input pins")
    independent_paths(inputs)
    for h in inputs.values():
        digest(h)
    tools = receipt["toolchains"]
    require(type(tools) is list and len(tools) <= 64, "invalid toolchain references")
    seen = set()
    for tool in tools:
        exact_fields(tool, ("name", "version", "kind", "sha256"), "toolchain")
        key = (component(tool["name"]).casefold(), component(tool["version"]).casefold())
        require(key not in seen, "duplicate toolchain reference")
        seen.add(key)
        require(tool["kind"] in ("managed-archive", "external-executable"),
                "unknown toolchain kind")
        digest(tool["sha256"])
    outputs = receipt["outputs"]
    require(type(outputs) is list and 1 <= len(outputs) <= 4096, "invalid outputs")
    seen.clear()
    for output in outputs:
        exact_fields(output, ("path", "sha256", "size", "mode"), "output")
        p = relative(output["path"])
        require(p not in seen, "duplicate output path")
        seen.add(p)
        digest(output["sha256"])
        require(type(output["size"]) is int and 0 <= output["size"] <= 8 * GIB,
                "invalid output size")
        require(type(output["mode"]) is int and output["mode"] in (0o600, 0o644, 0o700, 0o755),
                "invalid output mode")
    independent_paths(output["path"] for output in outputs)
    require(receipt["generation"] == manifest_id(receipt), "generation digest mismatch")
    return receipt


@dataclass
class Inventory:
    exists: object = None
    complete: bool = True
    allocated: int = 0
    logical: int = 0
    entries: int = 0
    symlinks: int = 0
    linked: int = 0
    held: int = 0
    reason: str = ""


class Budget:
    def __init__(self, entries=MAX_ENTRIES, seconds=SCAN_SECONDS):
        self.remaining = entries
        self.deadline = time.monotonic() + seconds

    def check(self):
        require(time.monotonic() < self.deadline, "global scan deadline reached")
        require(self.remaining > 0, "global scan entry limit reached")

    def take(self):
        self.check()
        self.remaining -= 1

    def timeout(self):
        self.check()
        return max(0.001, self.deadline - time.monotonic())


def mount_table():
    """Read only Linux kernel mount metadata, never cloud/provider content."""
    require(sys.platform.startswith("linux"), "mount identity unavailable")
    with open("/proc/self/mountinfo", "r", encoding="ascii", errors="strict") as file:
        data = file.read(1024 * 1024 + 1)
    require(len(data) <= 1024 * 1024, "mount table limit reached")
    rows = []
    for line in data.splitlines():
        left, right = line.split(" - ", 1)
        fields, fs = left.split(), right.split()[0]
        path = re.sub(r"\\([0-7]{3})", lambda m: chr(int(m[1], 8)), fields[4])
        rows.append((Path(path), int(fields[0]), fs))
    return rows


def admitted_mount(path, anchor, mounts):
    require(under(path, anchor), "inventory outside admitted root")
    def lookup(p):
        matches = [(m, ident, fs) for m, ident, fs in mounts if under(p, m)]
        require(bool(matches), "mount identity unavailable")
        depth = max(len(m.parts) for m, _, _ in matches)
        best = [(ident, fs) for m, ident, fs in matches if len(m.parts) == depth]
        require(len(best) == 1 and best[0][1] in LOCAL_FS, "unknown or provider mount held")
        return best[0][0]
    require(all(fs in LOCAL_FS for point, _, fs in mounts if under(path, point)),
            "unknown or provider mount ancestor held")
    root_mount = lookup(anchor)
    require(lookup(path) == root_mount, "nested mount held")
    return root_mount


def mount_id(fd):
    with open(f"/proc/self/fdinfo/{fd}", "r", encoding="ascii") as file:
        for line in file:
            if line.startswith("mnt_id:"):
                return int(line.split()[1])
    raise ValueError("descriptor mount identity unavailable")


def signature(st):
    return (st.st_dev, st.st_ino, st.st_mode, st.st_uid, st.st_nlink,
            st.st_size, st.st_mtime_ns, st.st_ctime_ns)


def inventory(path, *, anchor=None, skip=(), max_entries=MAX_ENTRIES,
              budget=None, mounts=None):
    """Bounded descriptor metadata scan; never follow links or read file contents.

    Count unique inode allocation for this one tree; no claim of reclaimable
    bytes or aggregation across hardlinked/shared-block trees.
    """
    result = Inventory()
    seen = set()
    budget = budget or Budget(max_entries)

    def hold(reason):
        result.complete = False
        result.held += 1
        if not result.reason:
            result.reason = reason

    def add(st):
        identity = private.identity(st)
        if identity not in seen:
            seen.add(identity)
            result.allocated += st.st_blocks * 512
            result.logical += st.st_size

    def walk(fd, root_device, root_mount, lexical, mounted, top=False, depth=0):
        if depth > MAX_DEPTH:
            hold("directory depth limit reached")
            return
        before = os.fstat(fd)
        add(before)
        with os.scandir(fd) as entries:
            for entry in entries:
                try:
                    budget.take()
                except ValueError as exc:
                    hold(str(exc))
                    return
                name = entry.name
                if top and name in skip:
                    continue
                result.entries += 1
                child_path = lexical / name
                if child_path in mounted:
                    hold("nested mount held before metadata probe")
                    continue
                try:
                    st = os.stat(name, dir_fd=fd, follow_symlinks=False)
                    if st.st_dev != root_device:
                        hold("different filesystem held")
                    elif stat.S_ISLNK(st.st_mode):
                        result.symlinks += 1
                        hold("symlink held")
                    elif st.st_uid != private.UID or st.st_mode & 0o022:
                        hold("unexpected owner or writable entry held")
                    elif stat.S_ISDIR(st.st_mode) or stat.S_ISREG(st.st_mode):
                        is_dir = stat.S_ISDIR(st.st_mode)
                        # Linux O_PATH obtains an inode descriptor without opening
                        # file contents or accidentally opening a swapped device.
                        flags = private.DIR if is_dir else (os.O_PATH | os.O_NOFOLLOW)
                        child = os.open(name, flags, dir_fd=fd)
                        try:
                            opened = os.fstat(child)
                            if signature(opened) != signature(st):
                                hold("entry changed before opening")
                                continue
                            if mount_id(child) != root_mount:
                                hold("nested mount held")
                                continue
                            if is_dir:
                                private.verify_dir(child, destination=True)
                                walk(child, root_device, root_mount, child_path, mounted,
                                     depth=depth + 1)
                            else:
                                add(opened)
                                if opened.st_nlink > 1:
                                    result.linked += 1
                                    hold("hardlink held")
                            if (signature(os.fstat(child)) != signature(opened)
                                    or signature(os.stat(name, dir_fd=fd, follow_symlinks=False))
                                    != signature(opened)):
                                hold("entry changed during scan")
                        finally:
                            os.close(child)
                    else:
                        hold("special file held")
                except (OSError, ValueError):
                    hold("unsafe or changing entry held")
        if signature(os.fstat(fd)) != signature(before):
            hold("directory changed during scan")

    try:
        require(private is not None and sys.platform.startswith("linux"),
                "non-Linux filesystem scan held")
        budget.check()
        path = Path(path)
        mounts = mounts if mounts is not None else mount_table()
        root_mount = admitted_mount(path, anchor or path.parent, mounts)
        mounted = {point for point, ident, _ in mounts if ident != root_mount and under(point, path)}
        with private.directory(str(path), missing=True) as fd:
            if fd is None:
                result.exists = False
            else:
                result.exists = True
                require(mount_id(fd) == root_mount, "root mount changed")
                before = os.fstat(fd)
                walk(fd, before.st_dev, root_mount, path, mounted, top=True)
                if signature(os.fstat(fd)) != signature(before):
                    hold("root changed during scan")
                budget.check()
                with private.directory(str(path)) as current:
                    if (signature(os.fstat(current)) != signature(before)
                            or mount_id(current) != root_mount):
                        hold("root identity changed during scan")
    except (OSError, ValueError) as exc:
        # Never include filesystem errors that can contain private entry names.
        hold(str(exc) if isinstance(exc, ValueError) else "unsafe or inaccessible root held")
    if result.exists is None:
        result.allocated = result.logical = result.entries = None
        result.symlinks = result.linked = None
    return asdict(result)


def local_git(source, budget, mounts):
    """Admit only ordinary, fully local .git directories; hold linked/partial stores."""
    gitdir = source / ".git"
    scan = inventory(gitdir, anchor=source, budget=budget, mounts=mounts)
    require(scan["exists"] is True and scan["complete"],
            "Git directory absent, linked, unsafe or incomplete")
    with private.directory(str(gitdir)) as fd:
        for name in ("commondir", "gitdir", "config.worktree"):
            require(not private.exists(fd, name), "linked Git metadata held")
        require(private.exists(fd, "HEAD"), "exact Git checkout required")
        with private.regular(fd, "HEAD"):
            pass
        with private.regular(fd, "config") as config:
            require(os.fstat(config).st_size <= 65536, "Git config limit reached")
    with private.directory(str(gitdir / "objects")):
        pass
    with private.directory(str(gitdir / "objects/info"), missing=True) as fd:
        if fd is not None:
            for name in ("alternates", "http-alternates"):
                require(not private.exists(fd, name), "Git alternate objects held")
    with private.directory(str(gitdir / "objects/pack"), missing=True) as fd:
        if fd is not None:
            with os.scandir(fd) as entries:
                for entry in entries:
                    budget.take()
                    require(not entry.name.endswith(".promisor"), "Git promisor pack held")
    return gitdir


def git_identity(gitdir):
    values = []
    for target in (gitdir, gitdir / "objects", gitdir / "objects/pack",
                   gitdir / "objects/info"):
        with private.directory(str(target), missing=True) as fd:
            values.append(None if fd is None else (signature(os.fstat(fd)), mount_id(fd)))
    with private.directory(str(gitdir)) as fd:
        for name in ("HEAD", "config", "packed-refs"):
            if private.exists(fd, name):
                with private.regular(fd, name) as file:
                    values.append(signature(os.fstat(file)))
            else:
                values.append(None)
    return tuple(values)


def bounded_command(command, *, env, timeout, stdout_limit, stderr_limit=64 * 1024):
    """Bound each pipe while reading; stop and reap the local child on failure.

    Never return stderr or failed output: even a local Git error may contain
    private path or configuration text. The caller supplies an isolated env.
    """
    require(timeout > 0 and stdout_limit > 0 and stderr_limit > 0,
            "invalid subprocess limits")
    deadline = time.monotonic() + timeout
    proc = subprocess.Popen(command, env=env, stdin=subprocess.DEVNULL,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            start_new_session=True)
    completed = False
    try:
        stdout = bytearray()
        stderr = bytearray()
        with selectors.DefaultSelector() as selector:
            selector.register(proc.stdout, selectors.EVENT_READ, (stdout, stdout_limit))
            selector.register(proc.stderr, selectors.EVENT_READ, (stderr, stderr_limit))
            while selector.get_map():
                remaining = deadline - time.monotonic()
                require(remaining > 0, "local Git subprocess deadline reached")
                events = selector.select(remaining)
                require(bool(events), "local Git subprocess deadline reached")
                for key, _ in events:
                    data, limit = key.data
                    chunk = os.read(key.fd, min(65536, limit - len(data) + 1))
                    if not chunk:
                        selector.unregister(key.fileobj)
                        continue
                    require(len(data) + len(chunk) <= limit, "local Git output limit reached")
                    data.extend(chunk)
        remaining = deadline - time.monotonic()
        require(remaining > 0, "local Git subprocess deadline reached")
        try:
            code = proc.wait(timeout=remaining)
        except subprocess.TimeoutExpired:
            raise ValueError("local Git subprocess deadline reached") from None
        completed = True
        require(code == 0, f"local subprocess failed (exit {code})")
        return bytes(stdout)
    finally:
        try:
            if not completed:
                # Isolated process group, not the caller's session. Kill before
                # reaping: the original PID must remain reserved even if a
                # descendant holds a pipe after its parent exits.
                try:
                    os.killpg(proc.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                try:
                    proc.wait(timeout=1)
                except subprocess.TimeoutExpired:
                    # A kernel-stalled child cannot be guaranteed to reap.
                    # SIGKILL is pending; hold rather than wait indefinitely.
                    raise ValueError("local Git subprocess cleanup held") from None
        finally:
            proc.stdout.close()
            proc.stderr.close()


def tracked_size(source, *, budget=None, mounts=None):
    """Use local-only exact Git tree metadata; never lazy-fetch or search parents."""
    budget = budget or Budget()
    try:
        require(private is not None and sys.platform.startswith("linux"),
                "non-Linux Git scan held")
        source = Path(source)
        gitdir = local_git(source, budget, mounts if mounts is not None else mount_table())
        env = {"PATH": os.defpath, "LANG": "C", "GIT_OPTIONAL_LOCKS": "0",
               "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull,
               "GIT_NO_LAZY_FETCH": "1", "GIT_TERMINAL_PROMPT": "0",
               "GIT_ALLOW_PROTOCOL": "", "GIT_PROTOCOL_FROM_USER": "0",
               "GIT_NO_REPLACE_OBJECTS": "1", "GIT_CEILING_DIRECTORIES": str(source.parent),
               "GIT_CONFIG_COUNT": "0"}
        command = ["git", f"--git-dir={gitdir}", f"--work-tree={source}"]
        identity = git_identity(gitdir)
        # Git itself can return just local key names without interpreting
        # includes. Never copy config values, which may contain credentials.
        config = bounded_command(command + ["config", "--local", "--no-includes",
                                            "--null", "--name-only", "--list"],
                                 timeout=budget.timeout(), env=env, stdout_limit=64 * 1024)
        keys = config.lower().split(b"\0")
        require(not any(key.startswith((b"include.", b"includeif."))
                        or key.endswith((b".promisor", b".partialclone",
                                        b".partialclonefilter", b".worktreeconfig"))
                        for key in keys), "Git include or partial clone held")
        require(git_identity(gitdir) == identity, "Git identity changed")
        def head():
            return bounded_command(command + ["rev-parse", "--verify", "HEAD"],
                                   timeout=budget.timeout(), env=env,
                                   stdout_limit=64 * 1024).strip().decode("ascii")
        commit = head()
        digest(commit, GIT_HEX)
        result = bounded_command(command + ["ls-tree", "-r", "-l", "-z", commit],
                                 timeout=budget.timeout(), env=env, stdout_limit=4 * MIB)
        count = total = 0
        for line in result.split(b"\0"):
            if not line:
                continue
            budget.take()
            meta = line.split(b"\t", 1)[0].split()
            if len(meta) == 4 and meta[1] == b"blob":
                total += int(meta[3])
                count += 1
        objects = bounded_command(command + ["count-objects", "-v"],
                                  timeout=budget.timeout(), env=env, stdout_limit=64 * 1024)
        sizes = {}
        for line in objects.splitlines():
            key, _, value = line.partition(b": ")
            if key in (b"size", b"size-pack"):
                sizes[key] = int(value) * 1024
        object_bytes = sum(sizes.values()) if len(sizes) == 2 else None
        require(head() == commit and git_identity(gitdir) == identity,
                "Git identity changed during scan")
        return {"files": count, "bytes": total, "target": SOURCE_LIMIT,
                "within_target": total <= SOURCE_LIMIT,
                "git_objects_estimated_bytes": object_bytes,
                "source_plus_git_objects_estimated_bytes": None if object_bytes is None else total + object_bytes}
    except (OSError, ValueError, subprocess.SubprocessError):
        return {"error": "tracked source size held; local exact Git metadata unavailable or incomplete",
                "target": SOURCE_LIMIT}


def describe(layout, profile):
    budgets = CAPS[profile]
    budget = Budget()
    try:
        mounts = mount_table()
    except (OSError, ValueError):
        mounts = []
    tracked = tracked_size(layout.source, budget=budget, mounts=mounts)
    cache = inventory(layout.cache, anchor=layout.home, skip=("scratch",), budget=budget, mounts=mounts)
    scratch = inventory(layout.scratch, anchor=layout.home, budget=budget, mounts=mounts)
    installed = inventory(layout.install, anchor=layout.home, budget=budget, mounts=mounts)
    known_legacy = {name: inventory(layout.source / name, anchor=layout.source,
                                    budget=budget, mounts=mounts) for name in LEGACY}
    return {
        "schema": 1, "phase": "diagnostics-only", "profile": profile,
        "paths": layout.json(), "path_resolution": "canonical Linux metadata only", "platform": platform_info(),
        "limits_bytes": budgets,
        "source": {"tracked": tracked,
                   "checkout_target_bytes": CHECKOUT_TARGET,
                   "generated": known_legacy},
        "managed": {"cache": cache, "scratch": scratch, "installed": installed},
        "over_budget": {
            "cache": None if not cache["complete"] else max(0, cache["allocated"] - budgets["cache"]),
            "scratch": None if not scratch["complete"] else max(0, scratch["allocated"] - budgets["scratch"]),
            "installed": None if not installed["complete"] else max(0, installed["allocated"] - budgets["installed"]),
        },
        "plan": {
            "cache_namespaces": list(CACHE_NAMESPACES),
            "note": "No installation, relocation, deletion or quota enforcement in stage one.",
            "legacy": "Hold legacy build trees until an installed generation passes health and rollback verification.",
            "protected": "Private data, existing user-managed tools, active/previous generations and unknown entries are never deletion candidates.",
            "gc": "No entries approved for removal: receipt, lease and ownership enforcement is a later stage.",
            "candidates": [],
        },
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("area", choices=("storage", "cache"))
    parser.add_argument("action", choices=("status", "plan", "gc"), nargs="?", default="status")
    parser.add_argument("--plan", action="store_true")
    parser.add_argument("--json", action="store_true")
    parser.add_argument("--profile", choices=tuple(CAPS), default="desktop")
    args = parser.parse_args()
    if args.action == "gc" and (args.area != "cache" or not args.plan):
        parser.error("only cache gc --plan is supported; no apply")
    if args.plan and args.action != "gc":
        parser.error("--plan is only accepted with cache gc")
    if args.area == "cache" and args.action == "plan":
        parser.error("use cache gc --plan")
    try:
        if platform.system() != "Linux" or private is None:
            raise ValueError("filesystem scan held; use workspace storage plan for Darwin lexical report")
        layout = resolve(Path(__file__).resolve().parents[1], Path.home(),
                         "Linux", os.getenv("XDG_CACHE_HOME"))
        report = describe(layout, args.profile)
        if args.json:
            print(json.dumps(report, indent=2, sort_keys=True))
        else:
            print("Workstation storage — read-only diagnostic (stage one)")
            print(f"Source: {layout.source}")
            print(f"Proposed installed runtime: {layout.install}")
            print(f"Proposed managed cache: {layout.cache}")
            print(f"Protected existing data: {layout.legacy_service_data}, {layout.legacy_sync_data}")
            tracked = report["source"]["tracked"]
            print(f"Tracked source: {tracked.get('bytes', 'unknown')} bytes / {SOURCE_LIMIT} target")
            print(f"Tracked source + Git objects estimate: {tracked.get('source_plus_git_objects_estimated_bytes', 'unknown')} bytes / {CHECKOUT_TARGET} advisory target")
            print("Usage (allocated / logical / target bytes; incomplete inventories held):")
            for name, data in report["managed"].items():
                state = "complete" if data["complete"] else "HELD: " + data["reason"]
                allocated = "unknown" if data["allocated"] is None else data["allocated"]
                logical = "unknown" if data["logical"] is None else data["logical"]
                print(f"  {name}: {allocated} / {logical} / {report['limits_bytes'][name]} ({state})")
            for name, data in report["source"]["generated"].items():
                print(f"  legacy {name}: {data['allocated']} allocated ({'reported only' if data['complete'] else 'held'})")
            print(report["plan"]["note"])
            print(report["plan"]["gc"])
        return 0
    except (OSError, ValueError) as exc:
        print(f"workstation storage: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
