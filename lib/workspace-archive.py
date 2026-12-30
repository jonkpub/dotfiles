"""One small text file, one canonical stored ZIP, one exclusive sibling."""
import ctypes
import hashlib
import io
import json
import os
from pathlib import Path
import re
import secrets
import stat
import subprocess
import sys
import unicodedata
import zipfile
from contextlib import ExitStack

CORE = Path(__file__).resolve().parents[1] / ".build/workstation"
LIMIT = 256 * 1024
DIR = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
LIBC = ctypes.CDLL(None, use_errno=True)


def require(ok):
    if not ok:
        raise ValueError


def policy(op, source):
    reply = subprocess.run([CORE, "archive-policy", op, source], check=True,
                           stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                           stderr=subprocess.DEVNULL, timeout=5)
    member, target = reply.stdout.decode("ascii").splitlines()
    require(all(name and "/" not in name and not name.startswith(".")
                for name in (member, target)))
    return member, target


def encode(member, data):
    buf = io.BytesIO()
    info = zipfile.ZipInfo(member)  # fixed date; no extras, comments or descriptors
    info.create_system = 3
    info.external_attr = (stat.S_IFREG | 0o600) << 16
    with zipfile.ZipFile(buf, "w", allowZip64=False) as archive:
        archive.writestr(info, data)
    return buf.getvalue()


def convert(op, member, raw):
    if op == "extract":
        # ZIP_STORED, ASCII: local header 30, central header 46, end 22.
        # Never feed untrusted size/count fields to a parser. Require byte
        # equality including both names, flags, offsets, mode and CRC.
        data = raw[30 + len(member):-(46 + len(member) + 22)]
        require(encode(member, data) == raw)
    else:
        data = raw
    require(len(data) <= LIMIT and b"\0" not in data)
    data.decode("utf-8")
    return encode(member, data) if op == "create" else data


def local(fd):
    # 64-bit Darwin statfs64 and Linux statfs. Same allowlist as file-io.
    buf = ctypes.create_string_buffer(4096)
    require(LIBC.fstatfs(fd, buf) == 0)
    if sys.platform == "darwin":
        require(int.from_bytes(buf.raw[64:68], sys.byteorder) & 0x1000
                and buf.raw[72:77] == b"apfs\0")
    else:
        require(ctypes.c_ulong.from_buffer(buf).value in
                (0xEF53, 0x9123683E, 0x58465342, 0x01021994, 0x794C7630))


def mount(fd):
    if sys.platform == "darwin":
        return os.fstat(fd).st_dev
    # st_dev alone cannot detect a Linux bind mount into a permitted tree.
    with open(f"/proc/self/fdinfo/{fd}", "rb") as stream:
        found = re.findall(rb"(?m)^mnt_id:\s*([0-9]+)$", stream.read(4096))
    require(len(found) == 1)
    return int(found[0])


def resident(st, visible=True):
    if sys.platform == "darwin":
        require(not st.st_flags & 0x40000000)  # SF_DATALESS
        require(not visible or not st.st_flags & 0x8000)  # UF_HIDDEN


def stamp(st):
    resident(st)
    require(stat.S_ISREG(st.st_mode) and st.st_uid == os.geteuid()
            and st.st_nlink == 1 and not st.st_mode & 0o7022
            and st.st_mode & 0o400 and st.st_size <= LIMIT + 298)
    return (st.st_dev, st.st_ino, st.st_mode, st.st_size, st.st_mtime_ns, st.st_ctime_ns)


def inspect(fd, name):
    return os.stat(name, dir_fd=fd, follow_symlinks=False)


def enabled(stack, fd):
    # Fail closed if the opt-out cannot be checked through real directories.
    for part in (".local", "share", "workstation", "features", "files.off"):
        try:
            st = inspect(fd, part)
        except FileNotFoundError:
            return
        require(part != "files.off" and stat.S_ISDIR(st.st_mode))
        resident(st, False)
        fd = os.open(part, DIR, dir_fd=fd)
        stack.callback(os.close, fd)
        require(os.path.samestat(st, os.fstat(fd)))


def parent(stack, source):
    home = os.environ["HOME"]
    require(source.startswith(home + "/"))
    depth = home.count("/")
    parts = source.split("/")[1:-1]
    require(0 < len(parts) <= 48)
    fd = os.open("/", DIR)
    stack.callback(os.close, fd)
    chain = []
    for i, name in enumerate(parts, 1):
        require(name not in ("", ".", ".."))
        before = inspect(fd, name)
        resident(before, i > depth)
        require(stat.S_ISDIR(before.st_mode))
        fd = os.open(name, DIR, dir_fd=fd)
        stack.callback(os.close, fd)
        st = os.fstat(fd)
        resident(st, i > depth)
        require(os.path.samestat(st, before))
        if i >= depth:
            local(fd)
            require(st.st_uid == os.geteuid() and not st.st_mode & 0o022
                    and st.st_mode & 0o500 == 0o500)
        if i == depth:
            enabled(stack, fd)
        elif i > depth:
            require(mount(fd) == chain[-1][2])
        chain.append((st.st_dev, st.st_ino, mount(fd)))
    return fd, chain


def available(fd, source, target):
    # Also reject aliases on case-sensitive volumes; cap the directory scan.
    found = False
    with os.scandir(fd) as entries:
        for count, entry in enumerate(entries, 1):
            require(count <= 4096)
            key = unicodedata.normalize("NFKC", entry.name).casefold()
            require(key != target.casefold())
            if key == source.casefold():
                require(entry.name == source)
                found = True
    require(found)
    try:
        inspect(fd, target)
    except FileNotFoundError:
        return
    raise FileExistsError


def read_file(parent_fd, name):
    expected = stamp(inspect(parent_fd, name))
    fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=parent_fd)
    with os.fdopen(fd, "rb") as f:
        require(mount(fd) == mount(parent_fd) and stamp(os.fstat(fd)) == expected)
        data = f.read(expected[3] + 1)
        require(len(data) == expected[3] and stamp(os.fstat(fd)) == expected)
    require(stamp(inspect(parent_fd, name)) == expected)
    return expected, data


def review(stack, op, source):
    require(len(source) < 4096)
    member, target = policy(op, source)
    fd, chain = parent(stack, source)
    name = os.path.basename(source)
    available(fd, name, target)
    version, raw = read_file(fd, name)
    output = convert(op, member, raw)
    plan = ["workspace-zip-v1", op, source, member, target, chain, version,
            hashlib.sha256(raw).hexdigest(), hashlib.sha256(output).hexdigest()]
    digest = hashlib.sha256(json.dumps(plan).encode()).hexdigest()
    return fd, target, output, digest


def publish(fd, target, data, recheck, rename, flag):
    # The staging file itself is private. No recursive cleanup or pathname
    # deletion after publication, even if someone immediately reuses the name.
    tmp = ".workspace-archive-" + secrets.token_hex(16)
    out = os.open(tmp, os.O_RDWR | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                  0o600, dir_fd=fd)
    created = os.fstat(out)
    committed = False
    try:
        with os.fdopen(out, "w+b", closefd=False) as f:
            require(f.write(data) == len(data))
            f.flush()
            os.fsync(out)
            staged = stamp(os.fstat(out))
            f.seek(0)
            require(f.read(len(data) + 1) == data)
            recheck()
            require(stamp(os.fstat(out)) == staged)
            require(stamp(inspect(fd, tmp)) == staged)
            require(rename(fd, tmp.encode(), fd, target.encode(), flag) == 0)
            committed = True
    finally:
        os.close(out)
        if not committed and os.path.samestat(created, inspect(fd, tmp)):
            os.unlink(tmp, dir_fd=fd)


def main(args):
    require(len(args) == 2 or (len(args) == 5 and args[2:4] == ["--apply", "--expect"]
                               and re.fullmatch("[a-f0-9]{64}", args[4])))
    op, source = args[:2]
    require(op in ("create", "extract") and ctypes.sizeof(ctypes.c_long) == 8)
    if sys.platform == "darwin":
        # sys/resource.h: disable dataless materialization for this process.
        # Checking SF_DATALESS alone leaves a race before open(2).
        require(LIBC.setiopolicy_np(3, 0, 1) == 0 and LIBC.getiopolicy_np(3, 0) == 1)
        rename, flag = LIBC.renameatx_np, 4  # RENAME_EXCL
    else:
        require(sys.platform == "linux")
        rename, flag = LIBC.renameat2, 1  # RENAME_NOREPLACE
    with ExitStack() as stack:
        fd, target, data, digest = review(stack, op, source)
        if len(args) == 2:
            print(f"Preview {op}: sibling {target} ({len(data)} bytes, private, no overwrite)")
            print(f"--apply --expect {digest}")
            return
        require(args[4] == digest)

        def recheck():
            with ExitStack() as fresh:
                require(review(fresh, op, source)[3] == digest)

        publish(fd, target, data, recheck, rename, flag)
        print(f"Published sibling {target}")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except Exception:
        sys.exit("Archive refused: check Files, local text/ZIP format, destination and preview.")
