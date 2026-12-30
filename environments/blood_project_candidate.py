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


def candidate(source, archive, output, scratch):
    if sys.platform != "linux":
        raise ValueError("project migration requires an isolated Linux runner")
    import workspace_storage as storage
    from shutil import which
    if not which("bwrap"):
        raise ValueError("bubblewrap required; do not run native project code without isolation")
    source,_ = br.admit_git(source)
    scratch = storage.canonical(str(Path(scratch).absolute()), existing=True)
    if scratch.is_relative_to(source):
        raise ValueError("scratch must be external to source")

    source, archive, output = [Path(p).absolute() for p in (source, archive, output)]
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
    with tempfile.TemporaryDirectory(prefix="blood-project-candidate.",dir=scratch) as temp:
        root = Path(temp).resolve()
        home, checkout, toolchain = root/"home", root/"checkout", root/"compiler"
        home.mkdir(mode=0o700)
        toolchain.mkdir(mode=0o700)
        # Strip environment credentials and use a dedicated HOME and cache.
        env = {k: v for k, v in os.environ.items() if k in {"PATH", "LANG", "LC_ALL", "LD_LIBRARY_PATH", "SSL_CERT_FILE", "SSL_CERT_DIR"}}
        env.update(HOME=str(home), GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL="/dev/null",
                   BLOOD_TOOLCHAIN="local", BLOOD_CACHE_DIR=str(root/"cache"),
                   BLOOD_JOBS="2", TMPDIR=str(root), GIT_NO_LAZY_FETCH="1", GIT_TERMINAL_PROMPT="0",
                   GIT_ALLOW_PROTOCOL="file", GIT_NO_REPLACE_OBJECTS="1")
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
        # Mount only the disposable project, compiler and minimal system tools.
        # No host home, credentials, external checkout, or network namespace.
        sandbox = ["bwrap","--unshare-all","--die-with-parent","--new-session","--cap-drop","ALL",
                   "--ro-bind","/usr","/usr","--ro-bind","/bin","/bin","--ro-bind","/lib","/lib",
                   "--proc","/proc","--dev","/dev","--tmpfs","/tmp","--dir","/etc"]
        if Path("/lib64").exists():
            sandbox += ["--ro-bind","/lib64","/lib64"]
        if Path("/etc/ld.so.cache").is_file():
            sandbox += ["--ro-bind","/etc/ld.so.cache","/etc/ld.so.cache"]
        sandbox += ["--bind",str(root),"/work","--ro-bind",str(checkout/".git"),"/work/checkout/.git",
                    "--ro-bind",str(toolchain),"/work/compiler","--chdir","/work/checkout","--clearenv",
                    "--setenv","PATH","/usr/bin:/bin","--setenv","HOME","/work/home",
                    "--setenv","TMPDIR","/tmp","--setenv","BLOOD_CACHE_DIR","/work/cache",
                    "--setenv","BLOOD_TOOLCHAIN","local","--setenv","BLOOD_OFFLINE","1",
                    "--setenv","BLOOD_JOBS","2","--setenv","GIT_CONFIG_NOSYSTEM","1",
                    "--setenv","GIT_CONFIG_GLOBAL","/dev/null","--setenv","GIT_ALLOW_PROTOCOL","",
                    "--setenv","GIT_OPTIONAL_LOCKS","0","--setenv","GIT_NO_LAZY_FETCH","1",
                    "--setenv","GIT_TERMINAL_PROMPT","0","--setenv","GIT_NO_REPLACE_OBJECTS","1"]
        def native(*params,capture=False):
            return run(sandbox+["/work/compiler/blood",*params],capture=capture)
        v = native("--version",capture=True).stdout.decode()
        if not v.startswith("blood "+newest+" ") or (toolchain/"share/skill/.version").read_text().strip() != newest:
            raise ValueError("archive compiler/skill identity mismatch")
        if (checkout/"package.lock").is_file():
            native("pkg","update","--offline")
        native("rewrite","--to",newest,"--from",old)
        native("rewrite","--to",newest,"--from",old,"--apply","--allow-dirty")
        native("check","--offline")
        native("lint")
        native("test","--offline")
        # Do not silently alter releases/build scripts or introduce new files.
        changes = run(["git","diff","--no-ext-diff","--no-textconv","--name-status","-z"],checkout,capture=True).stdout.split(b"\0")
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
        if run(["git","diff","--no-ext-diff","--no-textconv","--summary"],checkout,capture=True).stdout:
            raise ValueError("unexpected mode or file change")
        run(["git","diff","--no-ext-diff","--no-textconv","--check"],checkout)
        patch = run(["git","diff","--no-ext-diff","--no-textconv","--binary"],checkout,capture=True).stdout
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
    p.add_argument("--scratch", required=True, help="admitted local CI scratch directory outside source")
    args=p.parse_args()
    try:
        candidate(args.project,args.archive,args.output,args.scratch)
    except (OSError,ValueError,subprocess.SubprocessError) as e:
        print(f"Project candidate held: {type(e).__name__}",file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
