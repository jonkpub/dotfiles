"""Shared, read-only checks for Switchblade installation and managed startup."""
import hashlib
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
sys.path.insert(0,str(Path(__file__).resolve().parent))
import private_files

ROOT = Path(__file__).resolve().parents[1]
names = ("plugin.wasm", "switchblade.toml")


def require(ok, path):
    if not ok:
        raise RuntimeError(f"Unsafe, modified or missing: {path}")


def identity(p):
    require(p.resolve() == p, p)
    s = p.lstat()
    require(s.st_uid == os.getuid() and not s.st_mode & 0o022, p)
    if stat.S_ISDIR(s.st_mode):
        with private_files.directory(str(p)) as fd:
            current = os.fstat(fd)
            require((current.st_dev, current.st_ino, current.st_mode) ==
                    (s.st_dev, s.st_ino, s.st_mode), p)
    return s.st_dev, s.st_ino, s.st_mode


def read(p):
    ident = identity(p)
    require(stat.S_ISREG(ident[2]), p)
    with os.fdopen(os.open(p, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as f:
        s = os.fstat(f.fileno())
        require((s.st_dev, s.st_ino, s.st_mode) == ident and s.st_nlink == 1, p)
        private_files.verify_acl(f.fileno())
        require(s.st_size <= 64 << 20, p)
        data = f.read((64 << 20) + 1)
        require(len(data) == s.st_size, p)
        private_files.verify_acl(f.fileno())
        return ident, data


def plugin(p):
    ident = identity(p)
    require(stat.S_ISDIR(ident[2]) and not ident[2] & 0o077 and
            set(os.listdir(p)) == set(names), p)
    files = tuple(read(p / n) for n in names)
    # The paired WASM embeds the local service key. Reject group/other
    # access before any directory can be published outside private staging.
    require(all(not f[0][2] & 0o077 for f in files), p)
    return ident, files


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


# Native host processes do not need the invoking agent's credentials, proxy
# configuration or loader/language injection variables. This is an environment
# boundary, not a filesystem sandbox for a same-UID native process.
SYSTEM_PATH = "/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin"
LOCALE_KEYS = frozenset(("LANG","LC_ALL","LC_CTYPE","LC_COLLATE","LC_MESSAGES",
                         "LC_MONETARY","LC_NUMERIC","LC_TIME"))
GUI_KEYS = frozenset(("USER","LOGNAME","SHELL","DISPLAY","WAYLAND_DISPLAY",
                      "XAUTHORITY","DBUS_SESSION_BUS_ADDRESS","HYPRLAND_INSTANCE_SIGNATURE",
                      "WGPU_BACKEND","VK_DRIVER_FILES","XDG_CURRENT_DESKTOP","XDG_RUNTIME_DIR",
                      "XDG_DATA_DIRS","XDG_CONFIG_HOME","XDG_CACHE_HOME","XDG_DATA_HOME",
                      "XDG_SESSION_TYPE","SWITCHBLADE_HOME","TMPDIR"))


def native_env(home, *, gui=False):
    home = str(home)
    allowed = LOCALE_KEYS | (GUI_KEYS if gui else frozenset(("USER","LOGNAME")))
    env = {k: v for k, v in os.environ.items() if k in allowed}
    env.update(HOME=home, PATH=SYSTEM_PATH)
    if gui:
        # Only the actual desktop launch needs display/session context.
        # The caller has already validated HOME and custom SWITCHBLADE_HOME.
        return env
    env.update(SWITCHBLADE_HOME=home, TMPDIR=home,
               XDG_CONFIG_HOME=home+"/config", XDG_DATA_HOME=home+"/data",
               XDG_CACHE_HOME=home+"/cache", XDG_STATE_HOME=home+"/state")
    return env


def native_probe(host, *args, timeout=5, **kwargs):
    # Metadata/validation must not read the real launcher configuration or
    # inherit an agent environment. Keep output behavior explicit at callers.
    with tempfile.TemporaryDirectory(prefix="switchblade-probe-") as home:
        return subprocess.run([host, *args], env=native_env(Path(home).resolve()),
                              stdin=subprocess.DEVNULL, check=True, timeout=timeout, **kwargs)


def validate_host(host, pack):
    native_probe(host, "ext", "validate", pack, timeout=30)


def check_host(host, version):
    # Keep future stable versions eligible without allowing an unrelated
    # executable silently to change the host/SDK pairing on the next boot.
    info = host.stat()
    require(stat.S_ISREG(info.st_mode) and info.st_uid in (0, os.getuid())
            and not info.st_mode & 0o022 and os.access(host, os.X_OK), "launcher executable")
    got = native_probe(host, "--version", stdout=subprocess.PIPE,
                       stderr=subprocess.DEVNULL).stdout.strip()
    require(got in [f"switchblade {version} ({channel})".encode() for channel in ("stable", "local")],
            f"launcher version; install Switchblade {version} to match the template")


def installed(config):
    state = Path.home() / ".local/share/workstation/service"
    require(not identity(state)[2] & 0o077, "private service directory")
    kid, secret = read(state / "key")
    require(not kid[2] & 0o077 and re.fullmatch(b"[a-f0-9]{64}", secret), "service key")
    rid, digest = read(state / "plugin.sha256")
    require(not rid[2] & 0o077, "private plugin receipt")
    entry = plugin(config / "extensions/dotfiles")
    require(not entry[0][2] & 0o077 and all(not f[0][2] & 0o077 for f in entry[1]),
            "private installation")
    require(fingerprint(entry, secret) == digest and
            entry[1][1][1] == read(ROOT / "integrations/switchblade/switchblade.toml")[1],
            "plugin receipt or manifest; check workspace switchblade --preview")
    # Receipt, install directory and key identities distinguish re-pairing
    # even when the normalized template did not change. Never return the key.
    return version_for(digest), (kid, rid, entry[0], [f[0] for f in entry[1]], digest.decode("ascii"))


if __name__ == "__main__":
    if len(sys.argv) != 4 or sys.argv[1] != "--validate":
        sys.exit("Usage: workspace_pair.py --validate HOST PACK")
    validate_host(sys.argv[2], sys.argv[3])
