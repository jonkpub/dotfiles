"""Atomic native activation of a verified compiler/resource/skill directory.

The setup adapter verifies archive digests and the legacy tree against the
known release before calling this helper. This helper is not a downloader.
The stable path remains present throughout a supported kernel exchange. The previous
generation survives the staging trap at a version-specific recovery path.
"""
import argparse
import ctypes
import contextlib
import fcntl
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
    # Native kernel exchange; never fall back to a gap-producing rename pair.
    libc = ctypes.CDLL(None, use_errno=True)
    if sys.platform == "linux":
        fn = libc.renameat2
        fn.argtypes = (ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint)
        fn.restype = ctypes.c_int
        result = fn(-100, os.fsencode(a), -100, os.fsencode(b), 2)
    elif sys.platform == "darwin":
        fn = libc.renamex_np
        fn.argtypes = (ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint)
        fn.restype = ctypes.c_int
        result = fn(os.fsencode(a), os.fsencode(b), 2)
    else:
        raise ValueError("atomic generation exchange unavailable")
    if result != 0:
        e = ctypes.get_errno()
        raise OSError(e, os.strerror(e))
    fd = os.open(a.parent, os.O_DIRECTORY | os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


@contextlib.contextmanager
def activation_lock(parent, name=".blood-activation.lock"):
    if parent.resolve(strict=True) != parent:
        raise ValueError("redirected activation parent")
    regular_dir(parent)
    fd = os.open(parent/name, os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW|os.O_CLOEXEC, 0o600)
    try:
        s = os.fstat(fd)
        if not stat.S_ISREG(s.st_mode) or s.st_uid != os.getuid() or s.st_nlink != 1 or s.st_mode & 0o077:
            raise ValueError("unsafe activation lock")
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield fd
    finally:
        os.close(fd)


def activate(current, candidate, old, new):
    current = Path(current)
    with activation_lock(current.parent):
        return activate_locked(current, candidate, old, new)


def activate_locked(current, candidate, old, new):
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
    # Recheck the identities under the exclusive cooperating activation lock.
    if version(current) != old or version(slot) != new:
        raise ValueError("runtime changed before exchange")
    exchange(current, slot)
    if version(current) != new or version(slot) != old:
        raise ValueError("activation result unverified; recovery slot retained")
    return slot


def verify_setup_lock(parent, fd):
    parent = Path(parent)
    lock = parent/".blood-setup.lock"
    expected = lock.lstat()
    opened = os.fstat(fd)
    if not stat.S_ISREG(expected.st_mode) or expected.st_uid != os.getuid() or expected.st_nlink != 1 or expected.st_mode & 0o077:
        raise ValueError("unsafe setup lock")
    if (expected.st_dev,expected.st_ino) != (opened.st_dev,opened.st_ino):
        raise ValueError("setup lock descriptor mismatch")
    # An inherited shared open-file-description reasserts its held lock.
    # A stale env variable or unrelated FD cannot bypass a competing lock.
    fcntl.flock(fd,fcntl.LOCK_EX|fcntl.LOCK_NB)


def main():
    if len(sys.argv) == 4 and sys.argv[1] == "--verify-setup-lock":
        verify_setup_lock(sys.argv[2],int(sys.argv[3]))
        return 0
    if len(sys.argv) > 3 and sys.argv[1] == "--setup-lock":
        parent = Path(sys.argv[2])
        script = Path(sys.argv[3])
        with activation_lock(parent,".blood-setup.lock") as fd:
            env = {**os.environ,"WORKSTATION_BLOOD_SETUP_LOCK":str(parent),"WORKSTATION_BLOOD_SETUP_LOCK_FD":str(fd)}
            return subprocess.call(["bash",str(script),*sys.argv[4:]],env=env,pass_fds=(fd,))
    p = argparse.ArgumentParser()
    p.add_argument("current", type=Path)
    p.add_argument("candidate", type=Path)
    p.add_argument("old")
    p.add_argument("new")
    ns = p.parse_args()
    print(activate(ns.current, ns.candidate, ns.old, ns.new))


if __name__ == "__main__":
    sys.exit(main())
