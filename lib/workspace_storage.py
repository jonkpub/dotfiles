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
import stat
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import private_files as private

MIB = 1024**2
GIB = 1024**3
MAX_ENTRIES = 200_000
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


def canonical(path, *, existing=False):
    p = Path(path)
    require(p.is_absolute() and str(p) != "/" and str(p) == str(path),
            "expected a canonical absolute path")
    require(p.resolve(strict=existing) == p, "redirected or noncanonical path")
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
    source = canonical(source, existing=True)
    home = canonical(home, existing=True)
    install = canonical(home / ".local/opt/workstation")
    if system == "Darwin":
        cache = canonical(home / "Library/Caches/org.jonkpub.workstation")
    elif system == "Linux":
        parent = canonical(xdg_cache or home / ".cache")
        require(under(parent, home), "managed Linux cache must be below HOME")
        cache = canonical(parent / "workstation")
    else:
        raise ValueError("storage layout currently supports Linux and macOS")
    state = canonical(home / ".local/state/workstation")
    data = canonical(home / ".local/share/workstation")
    sync = canonical(home / ".local/share/dev-stack")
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
    for path, h in inputs.items():
        relative(path)
        digest(h)
    tools = receipt["toolchains"]
    require(type(tools) is list and len(tools) <= 64, "invalid toolchain references")
    seen = set()
    for tool in tools:
        exact_fields(tool, ("name", "version", "kind", "sha256"), "toolchain")
        key = (component(tool["name"]), component(tool["version"]))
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
    require(receipt["generation"] == manifest_id(receipt), "generation digest mismatch")
    return receipt


@dataclass
class Inventory:
    exists: bool = False
    complete: bool = True
    allocated: int = 0
    logical: int = 0
    entries: int = 0
    symlinks: int = 0
    linked: int = 0
    held: int = 0
    reason: str = ""


def inventory(path, *, skip=(), max_entries=MAX_ENTRIES):
    """Descriptor-relative size inventory; no files opened, no link followed.

    Count unique inode allocation, not a claim of reclaimable APFS bytes.
    Any unsafe/changed/incomplete subtree is held, not traversed or approved.
    """
    result = Inventory()
    seen = set()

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

    def walk(fd, root_device, top=False, depth=0):
        if depth > 64:
            hold("directory depth limit reached")
            return
        add(os.fstat(fd))
        for name in os.listdir(fd):
            if top and name in skip:
                continue
            if result.entries >= max_entries:
                hold("entry limit reached")
                return
            result.entries += 1
            try:
                st = os.stat(name, dir_fd=fd, follow_symlinks=False)
                if st.st_dev != root_device:
                    hold("different filesystem held")
                elif stat.S_ISLNK(st.st_mode):
                    result.symlinks += 1
                    hold("symlink held")
                elif st.st_uid != private.UID or st.st_mode & 0o022:
                    hold("unexpected owner or writable entry held")
                elif stat.S_ISDIR(st.st_mode):
                    child = os.open(name, private.DIR, dir_fd=fd)
                    try:
                        if private.identity(os.fstat(child)) != private.identity(st):
                            hold("directory changed")
                            continue
                        private.verify_dir(child, destination=True)
                        walk(child, root_device, depth=depth + 1)
                    finally:
                        os.close(child)
                elif stat.S_ISREG(st.st_mode):
                    add(st)
                    if st.st_nlink > 1:
                        result.linked += 1
                        hold("hardlink held")
                else:
                    hold("special file held")
            except (OSError, ValueError):
                hold("unsafe or changing entry held")

    try:
        with private.directory(str(path), missing=True) as fd:
            if fd is not None:
                result.exists = True
                walk(fd, os.fstat(fd).st_dev, top=True)
    except (OSError, ValueError):
        hold("unsafe or inaccessible root held")
    return asdict(result)


def tracked_size(source):
    """Inspect tracked HEAD tree metadata only, not untracked files or contents."""
    try:
        # Ignore inherited GIT_DIR/worktree/index/config overrides. Diagnostics
        # refer only to this source checkout, even in another project's shell.
        env = {"PATH": os.defpath, "LANG": "C", "GIT_OPTIONAL_LOCKS": "0",
               "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull}
        result = subprocess.run(["git", "-C", str(source), "ls-tree", "-r", "-l",
                                 "HEAD"], capture_output=True, text=True, check=True,
                                timeout=10, env=env)
        count = total = 0
        for line in result.stdout.splitlines():
            meta = line.split("\t", 1)[0].split()
            if len(meta) == 4 and meta[1] == "blob":
                total += int(meta[3])
                count += 1
        objects = subprocess.run(["git", "-C", str(source), "count-objects", "-v"],
                                 capture_output=True, text=True, check=True,
                                 timeout=10, env=env)
        sizes = {}
        for line in objects.stdout.splitlines():
            key, _, value = line.partition(": ")
            if key in ("size", "size-pack"):
                sizes[key] = int(value) * 1024
        object_bytes = sum(sizes.values()) if len(sizes) == 2 else None
        return {"files": count, "bytes": total, "target": SOURCE_LIMIT,
                "within_target": total <= SOURCE_LIMIT,
                "git_objects_estimated_bytes": object_bytes,
                "source_plus_git_objects_estimated_bytes": None if object_bytes is None else total + object_bytes}
    except (OSError, ValueError, subprocess.SubprocessError):
        return {"error": "tracked source size unavailable", "target": SOURCE_LIMIT}


def describe(layout, profile):
    budgets = CAPS[profile]
    cache = inventory(layout.cache, skip=("scratch",))
    scratch = inventory(layout.scratch)
    installed = inventory(layout.install)
    known_legacy = {name: inventory(layout.source / name) for name in LEGACY}
    return {
        "schema": 1, "phase": "diagnostics-only", "profile": profile,
        "paths": layout.json(), "platform": platform_info(),
        "limits_bytes": budgets,
        "source": {"tracked": tracked_size(layout.source),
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
        layout = resolve(Path(__file__).resolve().parents[1], Path.home(),
                         platform.system(), os.getenv("XDG_CACHE_HOME"))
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
                print(f"  {name}: {data['allocated']} / {data['logical']} / {report['limits_bytes'][name]} ({state})")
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
