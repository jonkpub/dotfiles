#!/usr/bin/env python3
"""Bounded host adapter. Blood owns version decisions and context rendering.

The only network operations are official release metadata, checksums and tag
lookup. No downloads of toolchains, executable instructions, or project builds.
"""
import argparse
import datetime as dt
import json
import os
from pathlib import Path
import re
import subprocess
import sys

import refresh_blood_pin as pin

ROOT = Path(__file__).resolve().parents[1]
MARKER = b"<!-- managed-by: dotfiles-blood-context-v1 -->"
VERSION = re.compile(r"(?:0|[1-9][0-9]{0,8})(?:\.(?:0|[1-9][0-9]{0,8})){2}")
sys.path.insert(0, str(ROOT / "lib"))
import private_files


def normalize(value):
    value = value.strip()
    return value if VERSION.fullmatch(value) else ""


def verified_release():
    release = json.loads(pin.fetch("https://api.github.com/repos/anomalyco/blood/releases/latest"))
    tag = release["tag_name"]
    if not tag.startswith("v") or not normalize(tag[1:]) or release.get("draft") or release.get("prerelease"):
        raise ValueError("invalid stable release")
    refs = dict((ref, sha) for sha, ref in (
        row.split() for row in subprocess.check_output(
            ["git", "ls-remote", pin.REPO + ".git", "refs/tags/" + tag, "refs/tags/" + tag + "^{}"],
            text=True, timeout=30).splitlines()))
    # Reject duplicate rows, including ambiguous checksum manifests.
    sums = {}
    for line in pin.fetch(f"{pin.REPO}/releases/download/{tag}/SHA256SUMS.txt").decode().splitlines():
        if not line.strip():
            continue
        digest, name = line.split()
        if name in sums:
            raise ValueError("duplicate checksum")
        sums[name] = digest
    result = pin.release_metadata(release, "0.0.0",
                                  {p: str(i) * 64 for i, p in enumerate(pin.PLATFORMS, 1)},
                                  refs, sums)
    if result is None:
        raise ValueError("no eligible stable release")
    version, _, rev = result
    return version, rev, sums


def verified_latest():
    version, rev, _ = verified_release()
    return version, rev


def tracked_pin(root):
    # Read committed native toolchain declarations or an explicit wrapper pin.
    # Legacy repos without a declared pin are unknown, never inferred from prose.
    root = Path(root).absolute()
    if any(p in {"CloudStorage", "Mobile Documents", "FileProvider", "FileProviderStorage", "com.apple.CloudDocs"} for p in root.parts) or root.is_symlink() or root.resolve() != root:
        raise ValueError("redirected or cloud project root")
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    env.update(GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL="/dev/null")
    args = ["git", "-C", str(root)]
    def git(*params):
        return subprocess.check_output(args + list(params), env=env, timeout=10, text=True, stderr=subprocess.DEVNULL)
    if Path(git("rev-parse", "--show-toplevel").strip()) != root:
        raise ValueError("expected project Git root")
    def blob(name, cap):
        tree = git("ls-tree", "HEAD", "--", name).strip()
        if not tree:
            return None
        match = re.fullmatch(r"100(?:644|755) blob ([0-9a-f]{40,64})\t"+re.escape(name), tree)
        if not match or int(git("cat-file", "-s", match[1])) > cap:
            raise ValueError("non-regular or oversized project pin")
        return git("cat-file", "blob", match[1])
    try:
        values = set()
        for name in ("workspace.blood", "package.blood"):
            manifest = blob(name, 64 * 1024)
            if manifest is None:
                continue
            declarations = re.findall(r'^\s*toolchain:\s*"([^"\n]+)"\s*[,]?\s*(?://.*)?$', manifest, re.M)
            if re.search(r'\btoolchain\s*:', manifest) and (len(declarations) != 1 or not normalize(declarations[0])):
                return "unknown"
            values.update(normalize(x) for x in declarations)
        explicit = blob(".blood-version", 64)
        if explicit is not None:
            if not normalize(explicit):
                return "unknown"
            values.add(normalize(explicit))
        return next(iter(values)) if len(values) == 1 else "unknown"
    except (ValueError, UnicodeError):
        return "unknown"


def compiler_version():
    try:
        output = subprocess.check_output(["blood", "--version"], timeout=10, text=True, stderr=subprocess.DEVNULL)
        match = re.match(r"blood (\S+)(?:\s|$)", output)
        return normalize(match[1]) if match else ""
    except (OSError, subprocess.SubprocessError):
        return ""


def skill_version(home):
    # Metadata is not an approval or trust proof. Avoid reading SKILL.md or
    # following an arbitrary unrecognized path as executable guidance.
    try:
        path = home / ".agents/skills/blood/.version"
        target = path.resolve(strict=True)
        allowed = (home / ".blood/toolchains", ROOT / ".build/runtime/blood")
        if not any(target.is_relative_to(p) for p in allowed):
            return ""
        if target.stat().st_size > 64 or not target.is_file():
            return ""
        return normalize(target.read_text())
    except (OSError, RuntimeError):
        return ""


def retained_rollback_versions():
    runtime = ROOT/".build/runtime"
    if not runtime.is_dir() or runtime.is_symlink():
        return ""
    versions = []
    for slot in sorted(runtime.glob("blood-previous.*"))[:32]:
        expected = normalize(slot.name.removeprefix("blood-previous."))
        if not expected or slot.is_symlink() or not slot.is_dir():
            continue
        try:
            version_file = slot/"share/skill/.version"
            if version_file.resolve() == version_file and version_file.stat().st_size <= 64 and normalize(version_file.read_text()) == expected:
                versions.append(expected)
        except OSError:
            continue
    return " ".join(versions)


def render(latest, revision, project=""):
    match = re.search(r"blood-(\d+\.\d+\.\d+)-linux-x86_64\.tar\.gz", (ROOT/"core/SHA256SUMS").read_text())
    current = normalize(match[1]) if match else ""
    home = Path.home()
    return subprocess.check_output(
        [str(ROOT / ".build/workstation"), "blood-release-context", current,
         compiler_version(), skill_version(home), latest, revision, project, retained_rollback_versions()],
        text=True, timeout=15)


def refresh(project=None, write=True):
    try:
        latest, revision = verified_latest()
        verified = True
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
        latest = revision = ""
        verified = False
    project_pin = tracked_pin(project) if project else ""
    text = render(latest, revision, project_pin)
    stamp = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    output = MARKER.decode() + "\n# Blood agent context\n\nChecked: " + stamp + "\n\n" + text
    if write:
        path = str(Path.home() / ".local/share/workstation/BLOOD_CONTEXT.md")
        state = private_files.map_state(path, MARKER)
        if state not in {"missing", "managed"}:
            raise ValueError("refusing to replace user-owned Blood context")
        private_files.write_map(path, MARKER, state, output.encode())
    return output, verified


def main():
    parser = argparse.ArgumentParser()
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--refresh", action="store_true", help="refresh private managed context")
    group.add_argument("--project", metavar="GIT_ROOT", help="read-only project migration guidance")
    group.add_argument("--preview", action="store_true", help="check without writing any context")
    args = parser.parse_args()
    try:
        output, verified = refresh(args.project, write=args.refresh)
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        print(f"Blood reconciliation held: {type(exc).__name__}", file=sys.stderr)
        return 1
    print(output, end="")
    return 0 if verified else 1


if __name__ == "__main__":
    sys.exit(main())
