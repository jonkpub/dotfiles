#!/usr/bin/env python3
"""Preview, apply or roll back Switchblade home cards, pins or aliases for Dotfiles."""
import argparse
from contextlib import contextmanager
import fcntl
import hashlib
import os
from pathlib import Path
import re
import secrets
import stat
import sys

FILE = "overrides.tsv"
WIDGETS = "widgets.tsv"
HOME_CARDS = ("plugin:dotfiles/apps", "plugin:dotfiles/review", "plugin:dotfiles/summary")
HEADER = "# switchblade-overrides v2"
DIR = os.O_DIRECTORY | os.O_NOFOLLOW | os.O_RDONLY
PACK = "ext:dotfiles"
BUILTINS = {"screenshots": "cmd:search_screenshots", "files": "cmd:search_files",
            "power": "cmd:keep_awake"}
PANELS = set(BUILTINS) | {"apps", "todos", "review", "status", "health", "toolchain"}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def absolute(raw):
    p = Path(raw)
    require(p.is_absolute() and p.anchor == "/" and p.parts[1:] and str(p) == raw
            and ".." not in p.parts and raw == raw.strip() and raw.isprintable()
            and "\\" not in raw, "expected a canonical absolute home path")
    return p


def directory(base, parts, *, create=False):
    fd = os.dup(base)
    try:
        for name in parts:
            if create:
                try:
                    os.mkdir(name, 0o700, dir_fd=fd)
                except FileExistsError:
                    pass
            child = os.open(name, DIR, dir_fd=fd)
            os.close(fd)
            fd = child
            s = os.fstat(fd)
            require(s.st_uid == os.geteuid() and not s.st_mode & 0o022,
                    "unsafe directory owner or permissions")
        return fd
    except BaseException:
        os.close(fd)
        raise


def config():
    home = absolute(os.environ.get("HOME", ""))
    custom = os.environ.get("SWITCHBLADE_HOME", "")
    require(not os.environ.get("SWITCHBLADE_CONTROL_SOCK"), "custom socket unsupported")
    if custom:
        root = absolute(custom)
        require(home in root.parents and root != home / ".local/share/switchblade",
                "Use a dedicated Switchblade store below HOME")
        cache = root / "cache"
        path, sock = root / "config", root / "control.sock"
    else:
        cache = home / ".cache/switchblade"
        path = home / ".config/switchblade"
        sock = home / ".local/share/switchblade/control.sock"
    require(home.resolve(strict=True) == home, "linked HOME")
    parent = os.open(home.parent, DIR)
    try:
        return directory(parent, path.relative_to(home.parent).parts), path, sock, cache
    finally:
        os.close(parent)


@contextmanager
def settings_lock(cache, filename):
    # Offline ctl keeps the lock inode across atomic overrides.tsv replacements.
    home = absolute(os.environ["HOME"])
    base = os.open(home, DIR)
    try:
        locks = directory(base, (cache / "locks").relative_to(home).parts, create=True)
    finally:
        os.close(base)
    try:
        name = filename + ".lock"
        flags = os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK
        lock = os.open(name, flags, 0o600, dir_fd=locks)
        try:
            info = os.fstat(lock)
            require(stat.S_ISREG(info.st_mode) and info.st_nlink == 1
                    and info.st_uid == os.geteuid() and not info.st_mode & 0o7077,
                    "unsafe settings lock")
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                raise ValueError("settings locked; retry after the offline edit finishes") from None
            require(os.path.samestat(info, os.stat(name, dir_fd=locks, follow_symlinks=False)),
                    "settings lock replaced")
            yield
        finally:
            os.close(lock)
    finally:
        os.close(locks)


def read(fd, name, limit=4 << 20):
    f = os.open(name, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW, dir_fd=fd)
    try:
        s = os.fstat(f)
        require(stat.S_ISREG(s.st_mode) and s.st_nlink == 1 and s.st_uid == os.geteuid()
                and not s.st_mode & 0o7022 and s.st_size <= limit, "unsafe file")
        with os.fdopen(f, "rb", closefd=False) as stream:
            data = stream.read(limit + 1)
        require(len(data) == s.st_size, "file changed during read")
        return data, s
    finally:
        os.close(f)


def installed(fd):
    pack = directory(fd, ("extensions", "dotfiles"))
    try:
        manifest = "switchblade.toml"
        source = Path(__file__).resolve().parents[1] / "integrations/switchblade" / manifest
        require(read(pack, manifest)[0] == source.read_bytes(), "installed manifest mismatch")
        wasm = read(pack, "plugin.wasm", 64 << 20)[0]
        require(wasm.startswith(b"\0asm\1\0\0\0"), "missing WebAssembly header")
    finally:
        os.close(pack)


def bindings(pairs):
    aliases, keys, rows = set(), set(), []
    for pair in pairs:
        cmd, _, alias = pair.partition("=")
        require(cmd in PANELS | {"reveal"}
                and re.fullmatch("[a-z][a-z0-9]{0,15}", alias), "invalid command or alias")
        key = f"{PACK}/{cmd}"
        require(alias not in aliases and key not in keys, "duplicate request")
        aliases.add(alias)
        keys.add(key)
        rows.append(f"A\t{alias}\t{key}\n")
    return aliases, keys, "".join(rows).encode()


def pins(commands, hide, first):
    require(all(cmd in PANELS for cmd in commands), "unknown panel")
    keys = [f"{PACK}/{cmd}" for cmd in commands]
    require(len(set(keys)) == len(keys), "duplicate request")
    # Switchblade's Linux catalog has Search Files, but neither Keep Awake
    # nor Search Screenshots. Never pre-hide an unrelated future command.
    hidden = [BUILTINS[cmd] for cmd in commands
              if hide and cmd in BUILTINS and (sys.platform == "darwin" or cmd == "files")]
    require(not hide or hidden, "No matching built-in on this platform; omit --hide-builtins")
    # Match OverrideStore.encode_tsv. File order is authoritative when
    # importing older files whose pins lack an explicit ordinal.
    require(first >= 0, STALE)
    rows = [f"P\t{key}\t{i}\n" for i, key in enumerate(keys, first)]
    rows.extend(f"X\t{key}\n" for key in hidden)
    return set(keys), set(hidden), "".join(rows).encode()


def validate(data, aliases, keys, hidden):
    widths = {"A": 2, "XE": 1, "X": 1, "P": 1}
    if hidden:
        widths["H"] = 4
    lines = data.decode("utf-8").split("\n")
    require(lines[0] == HEADER and lines[-1] == "" and b"\0" not in data and b"\r" not in data,
            "expected an existing LF-terminated v2 overrides file")
    for line in lines[1:]:
        require(not line.strip().startswith("# switchblade-overrides"), "mixed headers")
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        tag, *fields = line.split("\t")
        require(tag and tag == tag.strip() and fields, "malformed settings row")
        if tag == "P" and len(fields) == 2:
            # Native v2 writes a u64 index; the decoder uses file order.
            ordinal = fields.pop()
            require(re.fullmatch(r"[0-9]{1,20}", ordinal) and int(ordinal) < 1 << 64,
                    "malformed pin ordinal")
        if tag in widths:
            identifiers = fields[:1] if tag == "H" else fields
            require(len(fields) == widths[tag]
                    and all(x.strip() and "\\" not in x for x in identifiers),
                    "ambiguous or malformed routing row")
            key = identifiers[-1].strip()
            require(key not in hidden, "built-in already customized or hidden")
            if tag == "A" and aliases is not None:
                require(fields[0].strip().casefold() not in aliases and key not in keys,
                        "alias or target already bound")
            elif tag == "P" and aliases is None:
                require(key not in keys, "extension command already pinned")
            elif tag in ("XE", "X"):
                require(key != PACK and key not in keys, "extension hidden or disabled")


STALE = ("stale preview or changed settings; review current bindings in Switchblade. "
         "Preview again before applying. If settings were re-saved, undo the reviewed "
         "changes manually in Switchblade; automatic rollback requires the exact snapshot.")


def replace(fd, filename, snapshot, output):
    require(len(output) <= 4 << 20, "settings too large")
    name = ".routing-" + secrets.token_hex(12)
    tmp = os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600, dir_fd=fd)
    try:
        with os.fdopen(tmp, "wb") as stream:
            stream.write(output)
            stream.flush()
            os.fchmod(tmp, stat.S_IMODE(snapshot[1].st_mode))
            os.fsync(tmp)
        current, info = read(fd, filename)
        before, old = snapshot
        require(current == before and os.path.samestat(info, old)
                and info.st_ctime_ns == old.st_ctime_ns and info.st_mode == old.st_mode,
                STALE)
        os.replace(name, filename, src_dir_fd=fd, dst_dir_fd=fd)
    finally:
        try:
            os.unlink(name, dir_fd=fd)
        except FileNotFoundError:
            pass


def offline(sock):
    try:
        sock.lstat()
    except FileNotFoundError:
        return
    raise ValueError("control socket exists; refusing offline edit")


def commit(fd, sock, cache, filename, snapshot, output, undo):
    offline(sock)
    with settings_lock(cache, filename):
        offline(sock)
        replace(fd, filename, snapshot, output)
    print("Rolled back." if undo else "Applied. Save the preview digest for rollback.")


def home_layout(data):
    lines = data.decode("utf-8").split("\n")
    require(lines[0] == "SWITCHBLADE_WIDGETS_V1" and lines[-1] == ""
            and b"\0" not in data and b"\r" not in data,
            "expected an existing LF-terminated v1 widget layout")
    seen, positions = set(), {}
    keep = []
    for index, row in enumerate(lines[1:-1], 1):
        if not row or row.startswith("#") or re.fullmatch(r"PRICE\t[^\t]+", row):
            keep.append(row)
            continue
        slot = re.fullmatch(r"SLOT\t([a-zA-Z0-9_:./-]+)\t([01])", row)
        require(slot and slot[1] not in seen, "ambiguous or malformed widget layout")
        seen.add(slot[1])
        if slot[1] in HOME_CARDS:
            positions[slot[1]] = f"{index}{slot[2]}"
        else:
            keep.append(row)
    # Save only the original line numbers and enabled flags in the preview
    # token. No sidecar copy of other widgets or personal settings is needed.
    recipe = ".".join(positions.get(key, "0") for key in HOME_CARDS)
    first = [f"SLOT\t{key}\t1" for key in HOME_CARDS]
    result = "\n".join([lines[0], *first, *keep, ""]).encode()
    return result, recipe


def home_cards(args, fd, path, sock, cache):
    try:
        snapshot = read(fd, WIDGETS)
    except FileNotFoundError:
        raise ValueError("Save a layout in Switchblade’s Widgets menu first.") from None
    data, info = snapshot
    undo = args.rollback is not None
    if undo:
        require(re.fullmatch(r"[a-f0-9]{64}(\.(0|[1-9][0-9]{0,6}[01])){3}", args.rollback), STALE)
        entries = args.rollback.split(".")[1:]
        lines = data.decode("utf-8").split("\n")
        del lines[1:4]
        for entry, key in sorted(zip(entries, HOME_CARDS), key=lambda pair: int(pair[0])):
            if entry != "0":
                lines.insert(int(entry[:-1]), f"SLOT\t{key}\t{entry[-1]}")
        original = "\n".join(lines).encode()
    else:
        installed(fd)
        original = data
    updated, recipe = home_layout(original)
    if undo:
        require(updated == data, STALE)
    else:
        require(updated != data, "Home cards already set.")
    digest = hashlib.sha256(os.fsencode(path / WIDGETS) + b"\0" + str(info.st_mode).encode()
                            + b"\0" + original + b"\0" + updated).hexdigest() + "." + recipe
    print(path / WIDGETS)
    if not undo and args.apply is None:
        print("Enable Apps, Review and System in that order, including any of these currently disabled.")
        print("Keep all other widgets in their existing order with their enabled states unchanged.")
        print("Quit Switchblade. Save the full digest. Use --home --apply DIGEST --quit-confirmed")
        print("or restore the exact previous layout with --home --rollback DIGEST --quit-confirmed.")
        print("DIGEST", digest)
        return
    require(args.quit_confirmed, "quit Switchblade and pass --quit-confirmed")
    require(digest == (args.rollback if undo else args.apply), STALE)
    commit(fd, sock, cache, WIDGETS, snapshot, original if undo else updated, undo)


def main():
    parser = argparse.ArgumentParser(allow_abbrev=False, description=__doc__,
        epilog="Quit Switchblade before edits. Save the preview digest for rollback. "
               "Aliases affect search ranking only. Hotkeys never change.")
    parser.add_argument("bindings", nargs="*", metavar="COMMAND[=ALIAS]",
        help="apps, review, status, todos, health, toolchain, screenshots, power, files "
             "or (aliases only) reveal; omit =ALIAS with --pin")
    parser.add_argument("--pin", action="store_true", help="append pins to the empty launcher")
    parser.add_argument("--home", action="store_true", help="put Apps, Review and System first in a saved widget layout")
    parser.add_argument("--hide-builtins", action="store_true",
                        help="with --pin, hide matching built-ins from root results")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--apply", metavar="DIGEST")
    mode.add_argument("--rollback", metavar="DIGEST", help="same bindings, order and preview digest")
    parser.add_argument("--quit-confirmed", action="store_true")
    args = parser.parse_args()
    if args.home:
        require(not (args.bindings or args.pin or args.hide_builtins), "--home takes no other routing options")
    elif not args.bindings:
        parser.error("expected bindings, pins or --home")
    elif not args.pin:
        require(not args.hide_builtins, "--hide-builtins requires --pin")
        hidden = set()
        aliases, keys, rows = bindings(args.bindings)
    fd, path, sock, cache = config()
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if args.home:
            return home_cards(args, fd, path, sock, cache)
        snapshot = read(fd, FILE)
        data, info = snapshot
        undo = args.rollback is not None
        if args.pin:
            aliases = None
            first = data.count(b"\nP\t") - (len(args.bindings) if undo else 0)
            keys, hidden, rows = pins(args.bindings, args.hide_builtins, first)
        if undo:
            require(data.endswith(rows), STALE)
            original = data[:-len(rows)]
        else:
            installed(fd)
            original = data
        digest = hashlib.sha256(os.fsencode(path) + b"\0" + str(info.st_mode).encode()
                                + b"\0" + original + b"\0" + rows).hexdigest()
        expected = args.rollback if undo else args.apply
        if expected is not None:
            require(args.quit_confirmed, "quit Switchblade and pass --quit-confirmed")
            require(digest == expected, STALE)
        validate(original, aliases, keys, hidden)
        print(path / FILE)
        print("Remove:" if undo else "Append:", *rows.decode().splitlines(), sep="\n")
        if args.apply is None and not undo:
            if args.pin:
                print("P pins a Dotfiles view after existing pins. Select it in the empty launcher.")
                if hidden:
                    print("X hides a built-in from root results; it remains callable elsewhere.")
            print("Quit Switchblade. Save this digest and repeat the same flags and bindings with")
            print("--apply DIGEST --quit-confirmed; undo with --rollback DIGEST --quit-confirmed")
            print("DIGEST", digest)
            return
        commit(fd, sock, cache, FILE, snapshot, original if undo else original + rows, undo)
    finally:
        os.close(fd)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as error:
        sys.exit(f"routing: {error}")
