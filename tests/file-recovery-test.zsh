#!/bin/zsh
# Synthetic only. Fault injection and viewer suppression are compiled together.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
repo=${0:A:h:h}
[[ ! -L "$repo/.build" ]] || exit 1
mkdir -p "$repo/.build"
tmp=$(mktemp -d "$repo/.build/recovery.XXXXXXXX")
trap 'rm -r -- "$tmp" </dev/null' EXIT
export HOME=$tmp TMPDIR=$tmp
mkdir -p "$tmp/.build" "$tmp/Projects" "$tmp/Downloads"
"${CC:-cc}" -O2 -Wall -Wextra -Werror -DWORKSPACE_TRANSFER_FIXTURE \
  "$repo/native/workspace-file-io.c" -o "$tmp/.build/workspace-file-io"
cd "$tmp"
python3 - "${WS:-$repo/.build/workstation}" <<'PY'
from pathlib import Path
from contextlib import contextmanager
import os, select, subprocess, sys

io = ".build/workspace-file-io"
journal = Path(".local/share/workstation/file-ops")
intent = journal / "copy-intent"

def invoke(*args, code=0, **env):
    r = subprocess.run([io, *args], capture_output=True, env={**os.environ, **env}, timeout=20)
    assert r.returncode == code, (args, r.returncode, r.stderr)
    return r.stdout.decode().strip()

def stamp(path):
    st = path.lstat()
    return f"{st.st_dev}:{st.st_ino}:{st.st_ctime_ns}"

def duplicate(src, dst):
    return ["duplicate", src, dst, stamp(src)]

src, dst = Path("Projects/item.txt"), Path("Downloads/item.txt")
src.write_bytes(b"preserve\0data")
for suffix in (".ApP", ".RTFD", ".bundle", ".pages", ".iCloud"):
    parent = Path("Projects/unsafe" + suffix)
    parent.mkdir()
    leaf = parent / src.name
    leaf.write_bytes(b"inside")
    invoke(*duplicate(leaf, dst), code=1)
    invoke(*duplicate(src, parent / "other"), code=1)
    invoke("inventory", parent, "", stamp(parent), code=1)
    assert not dst.exists() and not (parent / "other").exists()
link = Path("Projects/link")
link.symlink_to(Path("Downloads").resolve())
invoke(*duplicate(src, link / dst.name), code=1)
placeholder = {"PLACEHOLDER_INO": str(src.stat().st_ino)}
invoke(*duplicate(src, dst), code=1, **placeholder)
invoke("transfercheck", src, dst, "", code=1, **placeholder)
if sys.platform == "darwin":
    invoke("quicklook", src, "", stamp(src), code=1, **placeholder)
    invoke("preview", src, "", stamp(src), code=1, **placeholder)
    invoke("preview", src, "", stamp(src))  # fixture stops before dispatch
invoke("move", src, dst, stamp(src), TRANSFER_STOP="short-record", code=75)
assert src.exists() and not dst.exists() and not list(journal.glob("*.log"))
invoke("move", src, dst, stamp(src))
job, = journal.glob("*.log")
invoke("restore", job.stem, "", code=1, **placeholder)
assert job.exists() and dst.exists() and not src.exists()
invoke("restore", job.stem, "")
print("Package, symlink, placeholder and move receipt checks passed")

# Match directory entries, since both spellings may stat to the same file.
old, new = Path("Projects/Case.txt"), Path("Projects/CASE.txt")
old.write_bytes(b"original")
inode = old.stat().st_ino
def spelling(item):
    assert [p.name for p in item.parent.iterdir() if p.lstat().st_ino == inode] == [item.name]
    assert item.read_bytes() == b"original"

invoke("move", old, old, stamp(old), code=1)
if new.exists():
    import fcntl
    def locked(*args):
        fd = os.open(old.parent, os.O_RDONLY)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX)
            invoke(*args, code=1)
        finally:
            os.close(fd)
    locked("move", old, new, stamp(old))
    extra = old.with_name("extra.txt")
    os.link(old, extra)
    invoke("move", old, new, stamp(old), code=1)
    extra.unlink()
    third = Path("Projects/case.txt")
    invoke("move", third, new, stamp(old), code=1)
    assert not list(journal.glob("*.log"))
    invoke("move", old, new, stamp(old), TRANSFER_STOP="move-intent", code=75)
    job, = journal.glob("*.log")
    before = stamp(old)
    invoke("restore", job.stem, "")
    assert stamp(old) == before and not job.exists()
    spelling(old)
    invoke("move", old, new, before)
    spelling(new)
    job, = journal.glob("*.log")
    locked("restore", job.stem, "")
    new.rename(third)
    invoke("restore", job.stem, "", code=1)
    spelling(third)
    third.rename(new)
    invoke("restore", job.stem, "", TRANSFER_STOP="move-restored", code=75)
    spelling(old)
    before = stamp(old)
    invoke("restore", job.stem, "")
    assert stamp(old) == before and not job.exists()
    invoke("move", old, new, before)
    job, = journal.glob("*.log")
    parked = old.with_name("parked.txt")
    new.rename(parked)
    new.write_bytes(b"replacement")
    invoke("restore", job.stem, "", code=1)
    assert job.exists() and new.read_bytes() == b"replacement"
    spelling(parked)
    new.unlink()
    parked.rename(new)
    new.write_bytes(b"edited")
    invoke("restore", job.stem, "", code=1)
    assert job.exists() and new.read_bytes() == b"edited" and new.name in os.listdir(new.parent)
    job.unlink()
    print("Case-only rename, parent locks, exact spelling and interrupted undo passed")
else:
    new.write_bytes(b"collision")
    invoke("move", old, new, stamp(old), code=1)
    spelling(old)
    assert new.read_bytes() == b"collision" and not list(journal.glob("*.log"))

# Legacy private Trash stored just device and inode. The exception is for
# regular leaves only; containing packages and new Trash actions stay blocked.
for index, suffix in enumerate((".pkg", ".pages"), start=1):
    ident = f"{index:032x}"
    note, stored = journal/f"{ident}.log", journal/ident
    leaf = Path("Projects/legacy"+suffix)
    stored.write_bytes(b"legacy")
    st = stored.stat()
    def receipt(name):
        note.write_text(f"{name}\n\n{st.st_dev} {st.st_ino}\n")
    for invalid in ("Projects/unsafe.pages/inside.pkg", "Projects/blocked.app",
                    "Projects/hidden.icloud", "Downloads/blocked.app.pkg"):
        receipt(invalid)
        invoke("restore", ident, "", code=1)
    receipt(leaf)
    leaf.write_bytes(b"collision")
    invoke("restore", ident, "", code=1)
    assert leaf.read_bytes() == b"collision" and stored.read_bytes() == b"legacy"
    leaf.unlink()
    os.link(stored, leaf)
    invoke("restore", ident, "", code=1)
    leaf.unlink()
    invoke("restore", ident, "")
    assert leaf.read_bytes() == b"legacy" and not note.exists()
    invoke("trash", leaf, "", stamp(leaf), code=1)
print("Legacy private Trash file restore and package boundaries passed")

# Scratch is recorded before data writes, including when gzip writes output
# and then exits nonzero due to a malformed trailer.
import gzip
broken = Path("Projects/broken.gz")
broken.write_bytes(gzip.compress(b"partial data"*4096)[:-6])
for args, fault in [(["expand", broken, dst, stamp(broken)], ""),
                    (duplicate(src, dst), "full"), (duplicate(src, dst), "stage-collision")]:
    before = set(journal.glob("*.scratch"))
    invoke(*args, code=1, TRANSFER_STOP=fault)
    note, = set(journal.glob("*.scratch")) - before
    stage = dst.parent/f".workspace-stage-{note.stem}"
    assert note.read_text() == str(dst) and (stage/"partial").is_file()
    assert not stage.stat().st_mode & 0o077
    assert not dst.exists() and not list(dst.parent.glob(".workspace-copy-*"))
    if fault == "stage-collision":
        assert (stage/"partial").read_bytes() == b"unrelated"
        assert (stage/"kept").read_bytes() == src.read_bytes()
    assert src.read_bytes() == b"preserve\0data"
page = subprocess.check_output([sys.argv[1], "monitor", str(Path.cwd()), "files", "no", "no"])
assert b"Check interrupted copy" in page and stage.name.encode() in page
notes = set(journal.glob("*.scratch"))
invoke(*duplicate(src, dst))
assert dst.read_bytes() == src.read_bytes() and set(journal.glob("*.scratch")) == notes
dst.unlink()
print("Corrupt gzip, ENOSPC, replacement safety and private staging passed")

tree = Path("Projects/set")
folder = tree / "nested"
folder.mkdir(parents=True)
file = folder / "data"
file.write_bytes(src.read_bytes())
target = Path("Downloads/set")
def tree_args():
    identity = stamp(tree)
    review = invoke("inventory", tree, "", identity)
    return ["copytree", tree, target, identity + "/" + review]

for item in (folder, file):
    invoke("inventory", tree, "", stamp(tree), code=1, PLACEHOLDER_INO=str(item.stat().st_ino))
if sys.platform.startswith("linux"):
    for point in ("no-mount-id", "child-mount"):
        invoke("inventory", tree, "", stamp(tree), code=1, TRANSFER_STOP=point)
        invoke(*tree_args(), code=1, TRANSFER_STOP=point)
        assert not target.exists()
for point in ("full", "writing", "corrupt", "extra-entry"):
    invoke(*tree_args(), TRANSFER_STOP=point, code=75 if point=="writing" else 1)
    assert not target.exists() and file.read_bytes() == src.read_bytes()
if sys.platform == "darwin":
    # Resource forks above the supported per-attribute budget must fail closed.
    fork = file / "..namedfork/rsrc"
    fork.write_bytes(b"x"*65537)
    invoke(*tree_args(), code=1)
    assert not target.exists() and fork.stat().st_size == 65537
    subprocess.run(["xattr", "-d", "com.apple.ResourceFork", file], check=True)

def attr(path):
    if sys.platform == "darwin":
        return subprocess.check_output(["xattr", "-p", "user.workspace", path]).strip()
    return os.getxattr(path, "user.workspace")

for item in (folder, file):
    if sys.platform == "darwin":
        subprocess.run(["xattr", "-w", "user.workspace", item.name, item], check=True)
    else:
        os.setxattr(item, "user.workspace", item.name.encode())
invoke(*tree_args())
for item in (tree, folder, file):
    copied = target / item.relative_to(tree)
    assert copied.stat().st_mtime_ns == item.stat().st_mtime_ns
    if sys.platform == "darwin":
        assert copied.stat().st_birthtime == item.stat().st_birthtime
    if item != tree:
        assert attr(copied) == attr(item)
assert (target / "nested/data").read_bytes() == src.read_bytes()
print("Folder interruption, corruption, metadata and retry checks passed")

# A collision after the intent was saved must not strand the receipt.
invoke("movetree", tree, target, tree_args()[-1], TRANSFER_STOP="move-intent", code=75)
note, = journal.glob("*.log")
collision = target / "unrelated"
collision.write_bytes(b"keep")
invoke("restore", note.stem, "")
assert not note.exists() and collision.read_bytes() == b"keep" and file.exists()
renamed = Path("Downloads/renamed")
invoke("movetree", tree, renamed, tree_args()[-1])
note, = journal.glob("*.log")
tree.mkdir()
invoke("restore", note.stem, "", code=1)
assert note.exists() and (renamed/"nested/data").exists()
tree.rmdir()
invoke("restore", note.stem, "")
assert not note.exists() and not renamed.exists() and attr(file) == b"data"
print("Interrupted folder move, collision and metadata-preserving undo passed")

with src.open("ab") as f:
    f.truncate(32*1024*1024+1)
args = duplicate(src, dst)
invoke(*args, TRANSFER_STOP="short-record", code=75)
assert not intent.exists() and not dst.exists()
invoke(*args, TRANSFER_STOP="copy-intent", code=75)
old = intent.read_text().splitlines()[0]
invoke("copycancel", old, "", "", code=1)
invoke("copyrecover", old, "", "")
# Freeze at the last publication boundary; no scheduler or sleep assumptions.
@contextmanager
def paused():
    with subprocess.Popen([io, *args], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          env={**os.environ, "TRANSFER_STOP":"before-publish"}) as worker:
        try:
            assert select.select([worker.stdout], [], [], 20)[0], "worker stalled"
            job = worker.stdout.readline().decode().strip()
            assert job
            yield job
        finally:
            try:
                worker.communicate(b"x", timeout=10)
            except subprocess.TimeoutExpired:
                worker.kill()
                worker.wait()
                raise
        assert worker.returncode == 1

with paused() as job:
    assert job and job != old
    invoke("copycancel", old, "", "", code=1)
    invoke("copycheck", old, "", "", code=1)
    assert invoke("copycheck", job, "", "") == "running"
    subprocess.run([sys.argv[1], "control", str(Path.cwd()), f"filecancel-{job}-v{job[:20]}"],
                   check=True, timeout=10)
assert not dst.exists() and intent.exists()
assert (journal / "copy-status").read_text().startswith("Cancelled\n")
scratch = list(dst.parent.glob(".workspace-copy-*"))
invoke(*args, code=1)
assert set(dst.parent.glob(".workspace-copy-*")) == set(scratch)
invoke("copyrecover", job, "", "")
assert (dst.parent / (".workspace-interrupted-" + job)).read_bytes() == src.read_bytes()
(dst.parent / (".workspace-interrupted-" + job)).unlink()
# A replaced journal entry must survive, and publication must stop.
with paused() as job:
    saved = journal/"saved-intent"
    intent.rename(saved)
    intent.write_bytes(b"unrelated")
assert intent.read_bytes() == b"unrelated" and not dst.exists()
intent.unlink()
saved.rename(intent)
invoke("copyrecover", job, "", "")
(dst.parent / (".workspace-interrupted-" + job)).unlink()
# A held source or journal descriptor can outlive its reviewed path.
for parent in (src.parent, journal):
    with paused() as job:
        parent.rename("displaced")
        parent.mkdir()
    assert not dst.exists() and not list(parent.iterdir())
    parent.rmdir()
    Path("displaced").rename(parent)
    assert intent.read_text().splitlines()[0] == job
    invoke("copyrecover", job, "", "")
    parked = dst.parent / (".workspace-interrupted-" + job)
    assert parked.read_bytes() == src.read_bytes()
    parked.unlink()
# A destination parent renamed out of the reviewed location is also unsafe.
with paused() as job:
    dst.parent.rename("old")
    dst.parent.symlink_to("old")
assert not dst.exists()
invoke("copyrecover", job, "", "", code=1)
dst.parent.unlink()
Path("old").rename(dst.parent)
invoke("copyrecover", job, "", "")
(dst.parent / (".workspace-interrupted-" + job)).unlink()
invoke(*args, TRANSFER_STOP="copy-published", code=75)
job, _, tmp, _ = intent.read_text().splitlines()
reused = dst.parent / tmp
reused.write_bytes(b"unrelated")
assert invoke("copycheck", job, "", "") == "interrupted"
invoke("copyrecover", job, "", "")
assert reused.read_bytes() == b"unrelated"
size = dst.stat().st_size
assert (journal/"copy-status").read_text().splitlines()[2] == f"{size} / {size} bytes"
assert dst.read_bytes() == src.read_bytes() and not intent.exists()
invoke("copyrecover", job, "", "", code=1)
print("Stale and late cancellation, retry and post-publication recovery passed")
PY
