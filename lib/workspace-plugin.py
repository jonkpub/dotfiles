"""Stage extension changes privately and retain the previous pair until service verification."""
import ctypes
import fcntl
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from workspace_pair import check_host, fingerprint, identity, names, native_env, plugin, read, require, validate_host, version_for

host, pack, dest, state = map(Path, sys.argv[1:])
receipt = state / "plugin.sha256"
key = state / "key"
binary = Path.cwd() / ".build/workstation"
# Keep the native fallback slots and their defaults behind the three home
# cards. Only seed a new pairing with no saved widget layout.
home_row = (b"SWITCHBLADE_WIDGETS_V1\n"
            b"SLOT\tplugin:dotfiles/apps\t1\n"
            b"SLOT\tplugin:dotfiles/review\t1\n"
            b"SLOT\tplugin:dotfiles/summary\t1\n"
            b"SLOT\tplugin:dotfiles/todos\t0\n"
            b"SLOT\tplugin:dotfiles/catalog\t0\n"
            b"SLOT\tplugin:dotfiles/sessions\t0\n"
            b"SLOT\tschedule\t1\nSLOT\ttimer\t1\nSLOT\tnow_playing\t1\n")
legacy = b"62b12b14364a0c413632657cdbc9ed8bf620c37189534531eac6453fa50e18cd 43259a91a5eb26555665d181d54617ef99f9494a8683b8edd6fe9a91bd02b15f\n"


def snapshot(p):
    if not os.path.lexists(p):
        return None
    return plugin(p) if p.name == "dotfiles" else read(p)


# Both directory and receipt publication must fail if a writer wins the
# destination. Plain rename(2) could silently replace even an empty directory.
libc = ctypes.CDLL(None, use_errno=True)
if sys.platform == "darwin":
    rename, exclusive = libc.renameatx_np, 4  # RENAME_EXCL
else:
    rename, exclusive = libc.renameat2, 1     # RENAME_NOREPLACE


def move(src, dst, expected):
    check_paths(src.parent, dst.parent)
    require(snapshot(src) == expected, src)
    a, b = dirs[src.parent], dirs[dst.parent]
    if rename(a, os.fsencode(src.name), b, os.fsencode(dst.name), exclusive):
        code = ctypes.get_errno()
        raise OSError(code, os.strerror(code), dst)


dirs = {}


def pin(p):
    ident = identity(p)
    fd = os.open(p, os.O_DIRECTORY | os.O_NOFOLLOW)
    s = os.fstat(fd)
    require(ident == (s.st_dev, s.st_ino, s.st_mode), p)
    dirs[p] = fd


def check_paths(*paths):
    for p in paths or dirs:
        s = os.fstat(dirs[p])
        require(identity(p) == (s.st_dev, s.st_ino, s.st_mode), p)


def install():
    pin(state)
    require(not os.fstat(dirs[state]).st_mode & 0o077, state)
    fcntl.flock(dirs[state], fcntl.LOCK_EX | fcntl.LOCK_NB)
    require(dest.parent.resolve() == dest.parent, dest.parent)
    dest.parent.mkdir(parents=True, exist_ok=True)
    pin(dest.parent)
    credential = read(key)
    secret = credential[1]
    require(not credential[0][2] & 0o077 and re.fullmatch(b"[a-f0-9]{64}", secret), key)
    core = read(binary)
    old, previous = snapshot(dest), snapshot(receipt)
    require(previous is None or not previous[0][2] & 0o077, receipt)
    widgets = dest.parent.parent / "widgets.tsv"
    seed = old is None and not os.path.lexists(widgets)
    if seed:
        pin(widgets.parent)
    current_digest = fingerprint(old, secret) if old else None
    if old:
        require(current_digest == (previous[1] if previous else legacy), dest)
    else:
        require(previous is None, receipt)

    def unchanged():
        check_paths()
        require(read(key) == credential, key)
        require(read(binary) == core and os.access(binary, os.X_OK), binary)
        require(snapshot(receipt) == previous, receipt)

    def service_config():
        # --check prints the destination and proposed unit. Check exact bytes
        # too: shell command substitution discards trailing newlines.
        output = subprocess.check_output(["bin/workspace-service", "--check"])
        path, _, body = output.partition(b"\n")
        unit = Path(os.fsdecode(path))
        require(body and unit.is_absolute() and unit.resolve() == unit, unit)
        existing = snapshot(unit)
        require(not existing or existing[1] == body, unit)
        return unit, body, existing

    config = service_config()
    candidate = plugin(pack)
    digest = fingerprint(candidate, secret)
    check_host(host, version_for(digest))
    validate_host(host, pack)
    require(plugin(pack) == candidate, pack)
    unchanged()
    require(snapshot(dest) == old, dest)

    work = Path(tempfile.mkdtemp(prefix=".plugin-", dir=dest.parent.parent))
    journal = Path(tempfile.mkdtemp(prefix="plugin-", dir=state))
    pin(work)
    pin(journal)
    staged = work / "config/extensions/dotfiles"
    saved = work / "dotfiles"

    def create(p, data):
        with p.open("xb") as f:
            f.write(data)
        result = read(p)
        require(result[1] == data, p)
        return result

    pending, original = journal / "next", journal / "previous"
    new = create(pending, digest)
    backup = create(original, previous[1]) if previous else None
    moves = []

    def publish(src, dst, expected):
        check_paths()
        move(src, dst, expected)
        moves.append((dst, src, expected))
        require(snapshot(dst) == expected, dst)

    try:
        active = old
        if current_digest != digest:
            subprocess.run([host, "ext", "install", pack, "--yes"],
                           env=native_env(work), stdin=subprocess.DEVNULL,
                           check=True, timeout=120)
            pin(staged.parent)
            active = plugin(staged)
            require(fingerprint(active, secret) == digest, staged)
            require(service_config() == config, "service configuration")
            unchanged()
            if old:
                publish(dest, saved, old)
            publish(staged, dest, active)
        unchanged()
        require(plugin(dest) == active, dest)
        # --apply exits successfully only after workspace-query summary --wait.
        subprocess.run(["bin/workspace-service", "--apply"], check=True)
        current = service_config()
        require(current == config or (not config[2] and current[:2] == config[:2]), config[0])
        unchanged()
        require(plugin(dest) == active, dest)
        if old and active != old:
            require(plugin(saved) == old, saved)
        if not previous or previous[1] != digest:
            if previous:
                publish(receipt, journal / "retired", previous)
            publish(pending, receipt, new)
        require(plugin(dest) == active and read(receipt)[1] == digest, dest)
        if seed and not os.path.lexists(widgets):
            # Publish after the authenticated service check. Exclusive
            # rename protects a preference saved concurrently by the host.
            layout = work / "widgets.tsv"
            publish(layout, widgets, create(layout, home_row))
    except BaseException:
        for src, dst, expected in reversed(moves):
            try:
                move(src, dst, expected)
                require(snapshot(dst) == expected, dst)
            except Exception as error:
                print(f"Rollback blocked: {error}", file=sys.stderr)
        print(f"Recovery: inspect {dest} and {receipt}; compare with {work} and {journal} "
              "before retrying. Check workspace-service --status.", file=sys.stderr)
        raise

    # Only discard recognized backups after the authenticated service check.
    try:
        check_paths()
        if active != old:
            if old:
                require(plugin(saved) == old, saved)
                for name in names:
                    (saved / name).unlink()
                saved.rmdir()
            staged.parent.rmdir()
            staged.parent.parent.rmdir()
        for p, expected in [(pending, new), (journal / "retired", previous)]:
            if os.path.lexists(p):
                require(read(p) == expected, p)
                p.unlink()
        if previous:
            require(read(original) == backup, original)
            original.unlink()
        journal.rmdir()
        work.rmdir()
    except Exception as error:
        print(f"Installed; inspect retained files in {work} and {journal}: {error}", file=sys.stderr)


def interrupt(signum, frame):
    raise InterruptedError("Installation interrupted")


signal.signal(signal.SIGTERM, interrupt)
signal.signal(signal.SIGHUP, interrupt)
try:
    install()
except Exception as error:
    sys.exit(f"Plugin installation failed: {error}")
