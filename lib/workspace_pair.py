"""Shared, read-only checks for Switchblade installation and managed startup."""
import hashlib
import os
from pathlib import Path
import re
import stat
import subprocess

ROOT = Path(__file__).resolve().parents[1]
names = ("plugin.wasm", "switchblade.toml")


def require(ok, path):
    if not ok:
        raise RuntimeError(f"Unsafe, modified or missing: {path}")


def identity(p):
    require(p.resolve() == p, p)
    s = p.lstat()
    require(s.st_uid == os.getuid() and not s.st_mode & 0o022, p)
    return s.st_dev, s.st_ino, s.st_mode


def read(p):
    ident = identity(p)
    require(stat.S_ISREG(ident[2]), p)
    with os.fdopen(os.open(p, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as f:
        s = os.fstat(f.fileno())
        require((s.st_dev, s.st_ino, s.st_mode) == ident and s.st_nlink == 1, p)
        require(s.st_size <= 64 << 20, p)
        data = f.read((64 << 20) + 1)
        require(len(data) == s.st_size, p)
        return ident, data


def plugin(p):
    ident = identity(p)
    require(stat.S_ISDIR(ident[2]) and set(os.listdir(p)) == set(names), p)
    return ident, tuple(read(p / n) for n in names)


def fingerprint(snapshot, secret):
    wasm, manifest = (data for _, data in snapshot[1])
    marker = b"DOTFILES_LOCAL_KEY_V1".ljust(64, b"~")
    require(wasm.startswith(b"\0asm") and wasm.count(secret) == 1, "plugin pairing")
    return ("%s %s\n" % tuple(hashlib.sha256(x).hexdigest()
            for x in (wasm.replace(secret, marker), manifest))).encode()


def version_for(digest):
    raw = read(ROOT / ".build/switchblade-sdk")[1]
    m = re.fullmatch(rb"v([0-9]+\.[0-9]+\.[0-9]+) [0-9a-f]{40} ([0-9a-f]{64})\n", raw)
    require(m and m[2] == digest.split()[0], "SDK receipt; rebuild with bin/build-switchblade")
    return m[1].decode("ascii")


def check_host(host, version):
    # Keep future stable versions eligible without allowing an unrelated
    # executable silently to change the host/SDK pairing on the next boot.
    info = host.stat()
    require(stat.S_ISREG(info.st_mode) and info.st_uid in (0, os.getuid())
            and not info.st_mode & 0o022 and os.access(host, os.X_OK), "launcher executable")
    got = subprocess.run([host, "--version"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                         stderr=subprocess.DEVNULL, check=True, timeout=5).stdout.strip()
    require(got in [f"switchblade {version} ({channel})".encode() for channel in ("stable", "local")],
            f"launcher version; install Switchblade {version} to match the template")


def installed(config):
    state = Path.home() / ".local/share/workstation/service"
    require(not identity(state)[2] & 0o077, "private service directory")
    kid, secret = read(state / "key")
    require(not kid[2] & 0o077 and re.fullmatch(b"[a-f0-9]{64}", secret), "service key")
    rid, digest = read(state / "plugin.sha256")
    entry = plugin(config / "extensions/dotfiles")
    require(not entry[0][2] & 0o077 and all(not f[0][2] & 0o077 for f in entry[1]),
            "private installation")
    require(fingerprint(entry, secret) == digest and
            entry[1][1][1] == read(ROOT / "integrations/switchblade/switchblade.toml")[1],
            "plugin receipt or manifest; check workspace switchblade --preview")
    # Receipt, install directory and key identities distinguish re-pairing
    # even when the normalized template did not change. Never return the key.
    return version_for(digest), (kid, rid, entry[0], [f[0] for f in entry[1]], digest.decode("ascii"))
