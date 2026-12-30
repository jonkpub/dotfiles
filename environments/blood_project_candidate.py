#!/usr/bin/env python3
"""Prepare a project-local Blood migration patch in a disposable cloud/CI clone.

No pushes, no changes to a real checkout, no arbitrary project shell scripts.
The native check/lint/test gate is necessary but is not the full app/deploy gate.
"""
import argparse
import hashlib
import os
from pathlib import Path
import platform
import re
import subprocess
import sys
import tarfile
import tempfile

import blood_reconcile as br


def digest(path):
    with path.open("rb") as f:
        h = hashlib.sha256()
        for chunk in iter(lambda: f.read(1024*1024), b""):
            h.update(chunk)
        return h.hexdigest()


def candidate(source, archive, output):
    source, archive, output = [Path(p).absolute() for p in (source, archive, output)]
    if source.resolve() != source or source.is_symlink():
        raise ValueError("canonical Git root required")
    if output.exists() or output.is_symlink() or output.parent.resolve() != output.parent:
        raise ValueError("output must be a new file in a canonical directory")
    if output.is_relative_to(source):
        raise ValueError("patch must be outside the source repository")
    newest, tag, sums = br.verified_release()
    arch = {"x86_64":"x86_64", "aarch64":"arm64", "arm64":"arm64"}.get(platform.machine())
    target = ("macos" if sys.platform == "darwin" else "linux") + "-" + str(arch)
    expected_name = f"blood-{newest}-{target}.tar.gz"
    if archive.name != expected_name or archive.is_symlink() or not archive.is_file() or digest(archive) != sums.get(expected_name):
        raise ValueError("archive does not match exact verified upstream release")
    # A clean, disposable clone from the integration branch (not the working tree).
    with tempfile.TemporaryDirectory(prefix="blood-project-candidate.") as temp:
        root = Path(temp).resolve()
        home, checkout, toolchain = root/"home", root/"checkout", root/"compiler"
        home.mkdir(mode=0o700)
        toolchain.mkdir(mode=0o700)
        # Strip environment credentials and use a dedicated HOME and cache.
        env = {k: v for k, v in os.environ.items() if k in {"PATH", "LANG", "LC_ALL", "LD_LIBRARY_PATH", "SSL_CERT_FILE", "SSL_CERT_DIR"}}
        env.update(HOME=str(home), GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL="/dev/null",
                   BLOOD_TOOLCHAIN="local", BLOOD_CACHE_DIR=str(root/"cache"),
                   BLOOD_JOBS="2", TMPDIR=str(root))
        def run(args, cwd=root, *, capture=False):
            return subprocess.run(list(map(str,args)), cwd=cwd, env=env, check=True, timeout=180,
                                  text=not capture, stdout=subprocess.PIPE if capture else None)
        run(["git","-c","core.hooksPath=/dev/null","clone","--no-local","--no-hardlinks",
             "--single-branch","--branch","dev","--no-recurse-submodules",source,checkout])
        old = br.tracked_pin(checkout)
        if not br.normalize(old) or tuple(map(int,old.split("."))) >= tuple(map(int,newest.split("."))):
            raise ValueError("no explicitly pinned upgrade candidate")
        # Only Blood's native manifest toolchain is automatically rewritten.
        # A wrapper marker may encode a separate build contract; hold for review.
        manifests = [checkout/n for n in ("workspace.blood", "package.blood")]
        if not any(p.is_file() and not p.is_symlink() and re.search(r'\btoolchain\s*:',p.read_text()) for p in manifests):
            raise ValueError("native explicit toolchain required; custom wrapper held")
        if (checkout/".blood-version").exists() or (checkout/".blood-version").is_symlink():
            raise ValueError("custom wrapper pin requires project-specific migration")
        with tarfile.open(archive, "r:gz") as tf:
            tf.extractall(toolchain, filter="data")
        blood = toolchain/"blood"
        v = run([blood,"--version"],capture=True).stdout.decode()
        if not v.startswith("blood "+newest+" ") or (toolchain/"share/skill/.version").read_text().strip() != newest:
            raise ValueError("archive compiler/skill identity mismatch")
        # Use only official compiler commands. Offline by default: a project
        # needing uncached deps is held for an explicitly scoped CI migration.
        env["BLOOD_OFFLINE"] = "1"
        if (checkout/"package.lock").is_file():
            run([blood,"pkg","update","--offline"],checkout)
        run([blood,"rewrite","--to",newest,"--from",old],checkout)
        run([blood,"rewrite","--to",newest,"--from",old,"--apply","--allow-dirty"],checkout)
        run([blood,"check","--offline"],checkout)
        run([blood,"lint"],checkout)
        run([blood,"test","--offline"],checkout)
        # Do not silently alter releases/build scripts or introduce new files.
        changes = run(["git","diff","--name-status","-z"],checkout,capture=True).stdout.split(b"\0")
        names = []
        for idx in range(0,len(changes)-1,2):
            status, name = changes[idx:idx+2]
            path = name.decode("utf-8")
            if status != b"M" or not (path.endswith(".blood") or path == "package.lock"):
                raise ValueError("unexpected migration change")
            names.append(path)
        if not names or not any(name in {"package.blood","workspace.blood"} for name in names):
            raise ValueError("no manifest migration")
        pins = []
        for manifest in manifests:
            if manifest.is_file() and not manifest.is_symlink():
                pins.extend(re.findall(r'^\s*toolchain:\s*"([^"\n]+)"\s*[,]?\s*(?://.*)?$', manifest.read_text(), re.M))
        if not pins or any(x != newest for x in pins):
            raise ValueError("candidate manifest pin not exactly updated")
        if run(["git","ls-files","--others","--exclude-standard"],checkout,capture=True).stdout:
            raise ValueError("unexpected untracked files; add explicit ignores and retry")
        run(["git","diff","--check"],checkout)
        patch = run(["git","diff","--binary"],checkout,capture=True).stdout
        base = run(["git","rev-parse","HEAD"],checkout,capture=True).stdout.decode().strip()
        fd = os.open(output,os.O_WRONLY|os.O_CREAT|os.O_EXCL|os.O_NOFOLLOW,0o600)
        with os.fdopen(fd,"wb") as f:
            f.write(patch)
            f.flush()
            os.fsync(f.fileno())
        print(f"Exact dev base {base}; verified Blood {old} -> {newest} ({tag}). Native gates passed. Patch only; project-specific gates and review still required.")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--project", required=True)
    p.add_argument("--archive", required=True)
    p.add_argument("--output", required=True)
    args=p.parse_args()
    try:
        candidate(args.project,args.archive,args.output)
    except (OSError,ValueError,subprocess.SubprocessError) as e:
        print(f"Project candidate held: {type(e).__name__}",file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
