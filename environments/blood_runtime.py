"""Atomic Linux activation of a verified compiler/resource/skill directory.

The setup adapter verifies archive digests and the legacy tree against the
known release before calling this helper. This helper is not a downloader.
The stable path remains present throughout a kernel exchange. The previous
generation survives the staging trap at a version-specific recovery path.
"""
import argparse
import ctypes
import os
from pathlib import Path
import re
import stat
import subprocess
import sys


def version(directory):
    binary = directory / "blood"
    if binary.is_symlink() or not binary.is_file():
        raise ValueError("not a regular compiler")
    line = subprocess.check_output([str(binary), "--version"], text=True, timeout=10)
    match = re.fullmatch(r"blood ([0-9]+\.[0-9]+\.[0-9]+) [^\n]+\n?", line)
    if not match:
        raise ValueError("unknown compiler identity")
    return match[1]


def regular_dir(path):
    s = path.lstat()
    if not stat.S_ISDIR(s.st_mode) or s.st_uid != os.getuid() or s.st_mode & 0o022:
        raise ValueError("unsafe generation directory")


def exchange(a, b):
    # Linux-only headless setup. No non-atomic rename fallback.
    if sys.platform != "linux":
        raise ValueError("atomic generation exchange requires Linux")
    libc = ctypes.CDLL(None, use_errno=True)
    fn = libc.renameat2
    fn.argtypes = (ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint)
    fn.restype = ctypes.c_int
    if fn(-100, os.fsencode(a), -100, os.fsencode(b), 2) != 0:
        e = ctypes.get_errno()
        raise OSError(e, os.strerror(e))
    fd = os.open(a.parent, os.O_DIRECTORY | os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def activate(current, candidate, old, new):
    current, candidate = Path(current), Path(candidate)
    if current.name != "blood" or current.parent.resolve() != current.parent:
        raise ValueError("expected canonical managed runtime")
    if not re.fullmatch(r"\d+\.\d+\.\d+", old) or not re.fullmatch(r"\d+\.\d+\.\d+", new) or old == new:
        raise ValueError("invalid generation identities")
    regular_dir(current)
    regular_dir(candidate)
    if version(current) != old or version(candidate) != new:
        raise ValueError("runtime changed before activation")
    if (candidate/"share/skill/.version").read_text().strip() != new:
        raise ValueError("candidate skill does not match compiler")
    slot = current.parent / ("blood-previous." + old)
    # If interrupted before exchange, the new archive remains in the slot.
    # Reuse only byte-identical candidate contents, never overwrite a recovery.
    if slot.exists() or slot.is_symlink():
        regular_dir(slot)
        if version(slot) != new or subprocess.run(["diff", "-qr", str(slot), str(candidate)],
                                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode:
            raise ValueError("previous-generation slot differs; preserving it")
    else:
        os.rename(candidate, slot)
    exchange(current, slot)
    if version(current) != new or version(slot) != old:
        raise ValueError("activation result unverified; recovery slot retained")
    return slot


def main():
    p = argparse.ArgumentParser()
    p.add_argument("current", type=Path)
    p.add_argument("candidate", type=Path)
    p.add_argument("old")
    p.add_argument("new")
    ns = p.parse_args()
    print(activate(ns.current, ns.candidate, ns.old, ns.new))


if __name__ == "__main__":
    main()
