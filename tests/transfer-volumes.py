#!/usr/bin/env python3
"""Opt-in cross-volume test for a disposable APFS image or Linux guest tmpfs.

Never use the caller's Projects/Downloads. Linux needs noninteractive mount
permission inside a disposable guest. The default test suites use no mounts.
"""
import argparse
import fcntl
import filecmp
import os
from pathlib import Path
import plistlib
import shutil
import signal
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
WS = ROOT / ".build/workstation"
MAC = sys.platform == "darwin"


def run(*argv, **kwargs):
    return subprocess.check_output(argv, timeout=60, **kwargs)


def exercise(home, size):
    env = dict(os.environ, HOME=str(home))
    journal = home / ".local/share/workstation/file-ops"
    name = f"sample {size}.txt"
    src = home / "Projects" / name
    dst = home / "Downloads" / name
    with src.open("xb") as out:
        out.write(b"Across volumes\n")
        out.seek(size - 1)
        out.write(b"!")
    src.chmod(0o640)
    if MAC:
        run("/usr/bin/xattr", "-w", "user.desktop", "yes", src)
    else:
        os.setxattr(src, "user.desktop", b"yes")
    original = src.stat()
    proof = home / f"proof-{size}"
    shutil.copyfile(src, proof)

    def verify(path, device):
        st = path.stat()
        assert st.st_dev == device and st.st_mode == original.st_mode
        assert st.st_size == size and st.st_mtime_ns == original.st_mtime_ns
        assert filecmp.cmp(path, proof, shallow=False)
        if MAC:
            assert run("/usr/bin/xattr", "-p", "user.desktop", path).strip() == b"yes"
        else:
            assert os.getxattr(path, "user.desktop") == b"yes"

    def control(action):
        return run(WS, "control", ROOT, action, env=env, cwd=home).decode()

    def choose(page, action):
        rows = run(WS, "monitor", ROOT, page, "no", "no", env=env, cwd=home)
        matches = [r.split("\t")[0] for r in rows.decode().splitlines()
                   if r.startswith(action + "-")]
        assert matches, action
        return matches[0]

    def finished(phase):
        if size <= 16 * 1024**2:
            return
        signal.alarm(45)
        try:
            with (journal / "copy-lock").open("r+") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                status = (journal / "copy-status").read_text().splitlines()
                assert status[0] == phase, status[0]
        finally:
            signal.alarm(0)

    control("filecut-" + str(src.relative_to(home)).encode().hex())
    move = choose("browse-0-" + b"Downloads".hex(), "filetransfer")
    start = time.monotonic()
    control(move)
    submitted = time.monotonic()
    finished("Moved")
    moved = time.monotonic()
    assert not src.exists()
    original_device = home.stat().st_dev
    other_device = dst.parent.stat().st_dev
    verify(dst, other_device)
    undo = choose("files", "fileundo")
    receipt = undo.split("-")[1]
    retained = src.parent / (".workspace-transfer-" + receipt) / "original"
    verify(retained, original_device)
    assert retained.stat().st_ino == original.st_ino
    control(undo)
    finished("Restored")
    assert not dst.exists() and src.stat().st_ino == original.st_ino
    verify(src, original_device)
    verify(dst.parent / (".workspace-transfer-" + receipt) / "copy", other_device)
    print(f"Move/undo {size} bytes: request {(submitted-start)*1000:.0f} ms, "
          f"verified move {(moved-start)*1000:.0f} ms; bytes, metadata, retention and original inode passed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--disposable-apfs" if MAC else "--guest-tmpfs",
                        required=True, action="store_true")
    parser.parse_args()
    if not __debug__ or not (MAC or sys.platform.startswith("linux")) or os.geteuid() == 0:
        raise SystemExit("Use a normal user on macOS or Linux with assertions enabled")
    os.umask(0o077)
    home = Path(tempfile.mkdtemp(prefix="desktop-volumes.")).resolve()
    target = home / "Downloads"
    target.mkdir()
    (home / "Projects").mkdir()
    try:
        if MAC:
            image = home / "scratch.dmg"
            run("hdiutil", "create", "-quiet", "-size", "160m", "-fs", "APFS",
                "-volname", "WorkspaceTransferTest", "-type", "UDIF", image)
            result = run("hdiutil", "attach", "-owners", "off", "-nobrowse",
                         "-noautoopen", "-mountpoint", target, "-plist", image)
            assert any(e.get("mount-point") == str(target)
                       for e in plistlib.loads(result)["system-entities"])
        else:
            run("sudo", "-n", "mount", "-t", "tmpfs", "-o",
                f"size=48m,mode=700,uid={os.getuid()},gid={os.getgid()}", "tmpfs", target)
        assert target.stat().st_dev != home.stat().st_dev
        assert target.stat().st_uid == os.getuid()
        target.chmod(0o700)
        exercise(home, 64)
        exercise(home, 20 * 1024**2 + 1)
    finally:
        # Never recurse through a mount if a worker is still using it.
        if target.stat().st_dev != home.stat().st_dev:
            if MAC:
                run("hdiutil", "detach", "-quiet", target)
            else:
                run("sudo", "-n", "umount", target)
        if not target.is_mount() and target.stat().st_dev == home.stat().st_dev:
            shutil.rmtree(home)


if __name__ == "__main__":
    main()
