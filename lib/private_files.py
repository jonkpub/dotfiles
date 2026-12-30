"""Private workstation writes; POSIX descriptor-relative paths on Linux/macOS.

Trust only root/current-UID ancestors, permitting sticky shared ancestors
such as /tmp. Mutation destinations must be in non-shared user-owned dirs.
macOS allow ACLs are conservatively refused (deny-only ACLs are retained).
This is a boundary against other principals, not adversarial same-UID code.
"""
import contextlib
import datetime
import errno
import fcntl
import os
import secrets
import stat
import subprocess
import sys

UID = os.geteuid()
DIR = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
FILE = os.O_NOFOLLOW | os.O_NONBLOCK
LEGACY = (
    b"# System Map",
    b"Map scope: local, private, and safe for ordinary agent context.",
    b"## Current workstation",
    b"## File and project placement",
    b"## Working rules",
    b"## Refresh policy",
)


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
def directory(path, *, create=False, missing=False):
    fd = os.open("/", DIR)
    try:
        verify_dir(fd)
        components = parts(path)
        for i, name in enumerate(components):
            try:
                child = os.open(name, DIR, dir_fd=fd)
            except FileNotFoundError:
                if create:
                    os.mkdir(name, 0o700, dir_fd=fd)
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


def verify_regular(st):
    if (not stat.S_ISREG(st.st_mode) or st.st_uid != UID
            or st.st_nlink != 1 or st.st_mode & 0o022):
        refuse("unsafe file (type, owner, hard links, or shared write access)")


def identity(st):
    return st.st_dev, st.st_ino


def unchanged(fd, parent, name):
    current = os.stat(name, dir_fd=parent, follow_symlinks=False)
    opened = os.fstat(fd)
    verify_regular(current)
    verify_regular(opened)
    verify_acl(fd)
    if identity(current) != identity(opened):
        refuse("file identity changed during operation")


@contextlib.contextmanager
def regular(parent, name, *, append=False):
    before = os.stat(name, dir_fd=parent, follow_symlinks=False)
    verify_regular(before)
    flags = os.O_RDWR | os.O_APPEND if append else os.O_RDONLY
    fd = os.open(name, flags | FILE, dir_fd=parent)
    try:
        unchanged(fd, parent, name)
        if identity(os.fstat(fd)) != identity(before):
            refuse("file changed before opening")
        yield fd
    finally:
        os.close(fd)


def read_all(fd):
    chunks = []
    while True:
        data = os.read(fd, 65536)
        if not data:
            return b"".join(chunks)
        chunks.append(data)


def write_all(fd, data):
    while data:
        n = os.write(fd, data)
        if n <= 0:
            raise OSError("write made no progress")
        data = data[n:]
    os.fsync(fd)


def exists(parent, name):
    try:
        os.stat(name, dir_fd=parent, follow_symlinks=False)
        return True
    except FileNotFoundError:
        return False


def exclusive(parent, name, data):
    fd = os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | FILE,
                 0o600, dir_fd=parent)
    try:
        verify_acl(fd)
        os.fchmod(fd, 0o600)
        write_all(fd, data)
    finally:
        os.close(fd)


def publish(parent, name, data, *, previous=None):
    """Publish complete private bytes without replacing unexpected entries."""
    temp = "." + name + "." + secrets.token_hex(16)
    fd = os.open(temp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | FILE,
                 0o600, dir_fd=parent)
    try:
        verify_acl(fd)
        os.fchmod(fd, 0o600)
        write_all(fd, data)
        unchanged(fd, parent, temp)
        if previous is None:
            os.link(temp, name, src_dir_fd=parent, dst_dir_fd=parent,
                    follow_symlinks=False)
        else:
            unchanged(previous, parent, name)
            os.replace(temp, name, src_dir_fd=parent, dst_dir_fd=parent)
    finally:
        # Never unlink a different entry after a failed publication.
        if exists(parent, temp) and identity(os.stat(
                temp, dir_fd=parent, follow_symlinks=False)) == identity(os.fstat(fd)):
            os.unlink(temp, dir_fd=parent)
        os.close(fd)


def adapter_state(path, marker):
    parent_path, name = os.path.split(path)
    try:
        with directory(parent_path, missing=True) as parent:
            if parent is None or not exists(parent, name):
                return "missing"
            with regular(parent, name) as fd:
                return "managed" if marker in read_all(fd).splitlines() else "user-owned"
    except (OSError, ValueError):
        return "unsafe"


def merge_adapter(path, backup_path, adapter_id, marker, bridge):
    parent_path, name = os.path.split(path)
    if not adapter_id.isascii() or not adapter_id.isalpha():
        refuse("invalid adapter id")
    with directory(parent_path) as parent, regular(parent, name, append=True) as fd:
        fcntl.flock(fd, fcntl.LOCK_EX)
        unchanged(fd, parent, name)
        original = read_all(fd)
        if marker in original.splitlines():
            refuse("adapter became managed during merge")
        with directory(backup_path, create=True) as backup:
            os.fchmod(backup, 0o700)
            stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
            backup_name = f"{adapter_id}-{stamp}-{secrets.token_hex(12)}.md"
            publish(backup, backup_name, original)
            unchanged(fd, parent, name)
            if os.fstat(fd).st_size != len(original):
                refuse("adapter contents changed after backup")
            os.fchmod(fd, 0o600)
            write_all(fd, b"\n" + bridge)
        print(os.path.join(backup_path, backup_name))


def map_state(path, marker):
    parent_path, name = os.path.split(path)
    with directory(parent_path, missing=True) as parent:
        if parent is None or not exists(parent, name):
            return "missing"
        with regular(parent, name) as fd:
            return map_content_state(read_all(fd), marker)


def map_content_state(data, marker):
    lines = data.splitlines()
    if lines and lines[0] == marker:
        return "managed"
    if all(line in lines for line in LEGACY):
        return "legacy"
    return "foreign"


def write_map(path, marker, expected, data):
    parent_path, name = os.path.split(path)
    with directory(parent_path, create=expected == "missing") as parent:
        if expected == "missing":
            publish(parent, name, data)
            return
        with regular(parent, name) as fd:
            original = read_all(fd)
            if map_content_state(original, marker) != expected:
                refuse("system map changed before publication")
            if expected == "legacy":
                data = marker + b"\n" + original
            publish(parent, name, data, previous=fd)


def project(path, *, apply=False, git=None, content=b""):
    parent_path, name = os.path.split(path)
    with directory(parent_path, create=apply, missing=not apply) as parent:
        if parent is not None and exists(parent, name):
            refuse("target already exists; refusing to reuse it")
        if not apply:
            return
        os.mkdir(name, 0o700, dir_fd=parent)
        fd = os.open(name, DIR, dir_fd=parent)
        try:
            verify_dir(fd, destination=True)
            exclusive(fd, "README.md", content)
            if git:
                exclusive(fd, "AGENTS.md", b"""# Project agent context

Read the canonical ~/AGENTS.md and the private ~/.local/share/workstation/SYSTEM_MAP.md.
For Blood work, read BLOOD_CONTEXT.md beside the System Map and obtain the exact
project compiler's shipped skill. Check the actual compiler pin with
~/dotfiles/bin/blood-reconcile --project "$PWD" once the project has a committed pin.
Use the project-native toolchain manifest, and record verified entry-point tests.
Upstream releases are candidates; do not substitute an untested compiler.
Keep changes on reviewed dev-based branches; preserve project-specific guidance.
""")
                # Pin the working directory rather than re-resolving its path.
                os.fchdir(fd)
                env = {key: value for key, value in os.environ.items()
                       if not key.startswith("GIT_")}
                subprocess.run([git, "init", "-q", "-b", "main", "--template="],
                               check=True, env=env)
        finally:
            os.close(fd)


def main():
    os.umask(0o077)
    action, *args = sys.argv[1:]
    if action == "check-dir":
        with directory(args[0], missing=True):
            pass
    elif action == "adapter-state":
        print(adapter_state(args[0], os.fsencode(args[1])))
    elif action == "create":
        parent_path, name = os.path.split(args[0])
        with directory(parent_path, create=True) as parent:
            publish(parent, name, sys.stdin.buffer.read())
    elif action == "merge-adapter":
        merge_adapter(*args[:3], os.fsencode(args[3]), sys.stdin.buffer.read())
    elif action == "map-state":
        print(map_state(args[0], os.fsencode(args[1])))
    elif action == "write-map":
        path, marker, expected = args
        content = sys.stdin.buffer.read()
        marker = os.fsencode(marker)
        if expected not in ("missing", "managed", "legacy"):
            refuse("unknown system map state")
        if expected != "legacy" and (
            not content.startswith(marker + b"\n")
            or b"## Refresh policy" not in content.splitlines()
        ):
            refuse("incomplete generated system map")
        write_map(path, marker, expected, content)
    elif action == "project-check":
        project(args[0])
    elif action == "project-create":
        project(args[0], apply=True, git=args[1] or None, content=sys.stdin.buffer.read())
    else:
        refuse("unknown private-file operation")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        print(f"private-files: {exc}", file=sys.stderr)
        sys.exit(1)
