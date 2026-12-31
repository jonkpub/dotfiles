"""Offline, create-only installation of the tracked shell and application profiles."""
import argparse
import contextlib
import errno
import os
from pathlib import Path
import shutil
import signal
import stat
import subprocess
import sys

UID = os.geteuid()
DIR = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
COMMON = {
    "AGENTS.md": "AGENTS.md",
    "profiles/common/git/.gitconfig": ".config/dotfiles/git/portable.gitconfig",
    "profiles/common/tmux/.tmux.conf": ".tmux.conf",
    "config/atuin/config.toml": ".config/atuin/config.toml",
    "config/broot/conf.hjson": ".config/broot/conf.hjson",
    "config/broot/verbs.hjson": ".config/broot/verbs.hjson",
}
SHELL = {
    **{f"profiles/common/zsh/{p}": p for p in (".zshenv", ".zprofile", ".profile", ".zshrc")},
    "config/starship.toml": ".config/starship.toml",
}
OMARCHY = {"profiles/common/bash/workflow.bash": ".local/share/dotfiles/bash/workflow.bash"}
WRAPPER = b"""# managed-by: dotfiles-git-wrapper-v1
# This writable local wrapper includes portable and local-only Git settings.
[include]
    path = ~/.config/dotfiles/git/portable.gitconfig
[include]
    path = ~/.config/dotfiles/local/gitconfig
"""


def refuse(reason):
    raise ValueError(reason)


def parts(path):
    if not path.startswith("/") or path == "/" or any(
        p in ("", ".", "..") for p in path[1:].split("/")
    ):
        refuse("expected a canonical absolute non-root path")
    return path[1:].split("/")


def verify_acl(fd):
    """Reject Darwin ACL grants not represented in the POSIX mode bits."""
    if sys.platform != "darwin":
        return
    import ctypes

    # Public Darwin <sys/acl.h> constants and descriptor API. Deny-only ACLs
    # (including the standard home-directory deny-delete entry) are safe.
    # https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man3/acl_get_fd_np.3.html
    lib = ctypes.CDLL(None, use_errno=True)
    ptr = ctypes.c_void_p
    lib.acl_get_fd_np.argtypes = (ctypes.c_int, ctypes.c_int)
    lib.acl_get_fd_np.restype = ptr
    lib.acl_valid.argtypes = (ptr,)
    lib.acl_get_entry.argtypes = (ptr, ctypes.c_int, ctypes.POINTER(ptr))
    lib.acl_get_tag_type.argtypes = (ptr, ctypes.POINTER(ctypes.c_int))
    lib.acl_free.argtypes = (ptr,)
    ctypes.set_errno(0)
    acl = lib.acl_get_fd_np(fd, 0x100)  # ACL_TYPE_EXTENDED
    if not acl:
        error = ctypes.get_errno()
        # An existing descriptor with no extended ACL reports ENOENT.
        # Other failures never justify trusting mode bits alone.
        if error == errno.ENOENT:
            os.fstat(fd)
            return
        raise OSError(error, "cannot inspect extended ACL")
    try:
        if lib.acl_valid(acl) != 0:
            refuse("cannot validate extended ACL")
        entry = ptr()
        index = 0  # ACL_FIRST_ENTRY
        while True:
            ctypes.set_errno(0)
            if lib.acl_get_entry(acl, index, ctypes.byref(entry)) != 0:
                # Darwin's documented end-of-list result is EINVAL.
                if ctypes.get_errno() == errno.EINVAL:
                    break
                refuse("cannot enumerate extended ACL")
            tag = ctypes.c_int()
            if lib.acl_get_tag_type(entry, ctypes.byref(tag)) != 0 or tag.value != 2:
                refuse("extended ACL contains an allow or unknown entry")
            index = -1  # ACL_NEXT_ENTRY
    finally:
        lib.acl_free(acl)


def verify_dir(fd, *, destination=False):
    st = os.fstat(fd)
    verify_acl(fd)
    if st.st_uid not in (0, UID):
        refuse("directory owned by another principal")
    if st.st_mode & 0o022 and (destination or not st.st_mode & stat.S_ISVTX):
        refuse("directory writable by another principal")
    if destination and st.st_uid != UID:
        refuse("destination directory not owned by invoking user")


@contextlib.contextmanager
def directory(path, *, created=None, missing=False):
    fd = os.open("/", DIR)
    try:
        verify_dir(fd)
        components = parts(path)
        for i, name in enumerate(components):
            try:
                child = os.open(name, DIR, dir_fd=fd)
            except FileNotFoundError:
                if created is not None:
                    os.mkdir(name, 0o700, dir_fd=fd)
                    record(created, fd, name, folder=True)
                    child = os.open(name, DIR, dir_fd=fd)
                elif missing:
                    yield None
                    return
                else:
                    raise
            os.close(fd)
            fd = child
            verify_dir(fd, destination=i == len(components) - 1)
        yield fd
    finally:
        os.close(fd)


def profile(requested):
    system = subprocess.check_output(["uname", "-s"], text=True).strip()
    if system == "Darwin":
        detected = "darwin"
    elif system == "Linux":
        detected = "omarchy" if shutil.which("omarchy") or Path("/usr/share/omarchy").is_dir() else "linux"
    else:
        refuse(f"unsupported operating system: {system}")
    if requested not in ("auto", detected):
        refuse(f"requested profile {requested} does not match this workstation ({detected})")
    return detected


def sources(root, selected):
    if not root.is_absolute():
        refuse("DOTFILES_SOURCE_DIR must be an absolute path")
    if root.resolve(strict=True) != root:
        refuse("source must be a canonical Git worktree root")
    # Ignore unrelated Git environment overrides, remote helpers and lazy fetches.
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    env.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1", GIT_ALLOW_PROTOCOL="",
               GIT_NO_LAZY_FETCH="1", GIT_TERMINAL_PROMPT="0")

    def git(*args):
        return subprocess.check_output(["git", "-c", "core.fsmonitor=false", *args], cwd=root, env=env)

    if git("rev-parse", "--show-toplevel") != os.fsencode(root) + b"\n":
        refuse("source must be the Git worktree root")
    tracked = set(git("ls-files", "-z", "--cached").split(b"\0"))
    package = "Brewfile" if selected == "darwin" else "packages.txt"
    reference = f"profiles/{selected}/{package}"
    links = {**(OMARCHY if selected == "omarchy" else SHELL), **COMMON}
    for relative in [reference, *links]:
        item = root / relative
        if (os.fsencode(relative) not in tracked or item.resolve() != item
                or not item.is_file() or item.stat().st_nlink != 1):
            refuse(f"source must be a regular tracked file in this worktree: {item}")
    print(f"selected profile: {selected}")
    print(f"package reference: {reference} (not installed by this command)")
    return {target: str(root / source) for source, target in links.items()}


def info(fd, name):
    try:
        return os.stat(name, dir_fd=fd, follow_symlinks=False)
    except FileNotFoundError:
        return None


def plan(home, links, keep_local):
    missing = {}
    conflicts = 0
    for target, source in {**links, ".gitconfig": None}.items():
        dest = home / target
        with directory(str(dest.parent), missing=True) as fd:
            st = info(fd, dest.name) if fd is not None else None
            if not st:
                missing[dest] = source
                print(f"LINK    {dest} -> {source}" if source else f"CREATE  [Git global wrapper] {dest}")
            elif source is None:
                # Never inspect or replace a user's Git file, including a symlink.
                print(f"PRESERVE [Git global wrapper] {dest}")
            elif stat.S_ISLNK(st.st_mode) and os.readlink(dest.name, dir_fd=fd) == source:
                print(f"KEEP    {dest} -> {source}")
            elif keep_local and stat.S_ISREG(st.st_mode):
                print(f"LOCAL   preserving {dest}")
            else:
                print(f"CONFLICT refusing to replace existing path: {dest}", file=sys.stderr)
                conflicts += 1
    if conflicts:
        refuse(f"{conflicts} conflict(s); no changes were made.")
    return missing


def record(created, fd, name, folder=False):
    st = info(fd, name)
    created.append((os.dup(fd), name, st, folder))


def apply(missing):
    # Keep each parent open for rollback. Only unlink the exact inode we created.
    created = []
    try:
        for dest, source in missing.items():
            with directory(str(dest.parent), created=created) as fd:
                if source is not None:
                    os.symlink(source, dest.name, dir_fd=fd)
                    record(created, fd, dest.name)
                else:
                    flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW
                    with os.fdopen(os.open(dest.name, flags, 0o600, dir_fd=fd), "wb") as handle:
                        record(created, fd, dest.name)
                        verify_acl(handle.fileno())
                        handle.write(WRAPPER)
                        handle.flush()
                        os.fsync(handle.fileno())
    except BaseException:
        print("Installation failed; rolling back links created by this run.", file=sys.stderr)
        for fd, name, original, folder in reversed(created):
            try:
                current = info(fd, name)
                if current and original and os.path.samestat(current, original):
                    (os.rmdir if folder else os.unlink)(name, dir_fd=fd)
            except OSError as error:
                print(f"Rollback preserved {name}: {error}", file=sys.stderr)
        raise
    finally:
        for fd, *_ in created:
            os.close(fd)


def interrupted(signum, frame):
    raise InterruptedError(f"signal {signum}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, prog="install-core", allow_abbrev=False)
    parser.add_argument("--profile", choices=["auto", "darwin", "linux", "omarchy"], action="append")
    parser.add_argument("--keep-local", action="store_true", help="skip existing regular files")
    parser.add_argument("--apply", action="count", default=0, help="create missing links")
    parser.add_argument("--dry-run", action="count", default=0, help="preview changes (default)")
    args = parser.parse_args()
    if args.profile and len(args.profile) != 1:
        parser.error("--profile may be specified once")
    if args.apply + args.dry_run > 1:
        parser.error("choose only one of --dry-run or --apply")
    raw = os.environ.get("HOME", "")
    home = Path(raw)
    if not home.is_absolute() or raw == "/" or str(home.resolve()) != raw or not home.is_dir():
        refuse("HOME must be an existing, absolute, canonical, non-root directory")
    root = Path(os.environ.get("DOTFILES_SOURCE_DIR") or Path(__file__).resolve().parents[1])
    missing = plan(home, sources(root, profile(args.profile[0] if args.profile else "auto")), args.keep_local)
    if args.apply:
        for signum in (signal.SIGTERM, signal.SIGHUP):
            signal.signal(signum, interrupted)
        apply(missing)
        print("Core bootstrap complete. Packages, services and optional tools are unchanged.")
    else:
        print("Dry run complete; no files were changed. Re-run with --apply to install.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError, RuntimeError) as error:
        sys.exit(f"install-core: {error}")
