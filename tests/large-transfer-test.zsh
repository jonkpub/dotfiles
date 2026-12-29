#!/bin/zsh
# Only the volume boundary and explicit fault points are simulated.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
repo=${0:A:h:h}
[[ ! -L "$repo/.build" ]] || exit 1
mkdir -p "$repo/.build"
tmp=$(mktemp -d "$repo/.build/large-transfer.XXXXXXXX")
trap 'rm -r -- "$tmp" </dev/null' EXIT
export HOME=$tmp TMPDIR=$tmp
mkdir -p "$tmp/.build" "$tmp/Projects" "$tmp/Downloads"
"${CC:-cc}" -O2 -Wall -Wextra -Werror -DWORKSPACE_TRANSFER_FIXTURE \
  "$repo/native/workspace-file-io.c" -o "$tmp/.build/workspace-file-io"
cd "$tmp"
python3 - "${WS:-$repo/.build/workstation}" <<'PY'
import fcntl, filecmp, os, signal, subprocess, sys
from contextlib import contextmanager
from pathlib import Path

io = ".build/workspace-file-io"
journal = Path(".local/share/workstation/file-ops")
src, dst = Path("Projects/data"), Path("Downloads/data")
size = 16 * 1024**2 + 1

def run(*args, fault="", code=0):
    p = subprocess.run(args, env={**os.environ, "TRANSFER_STOP": fault},
                       capture_output=True, text=True, timeout=10)
    assert p.returncode == code, (args, p.returncode, p.stderr)
    return p.stdout.strip()

def panel(page="files"):
    return run(sys.argv[1], "monitor", Path.cwd(), page, "no", "no")

def control(action, **opts):
    return run(sys.argv[1], "control", Path.cwd(), action, **opts)

def move():
    return [io, "transfer", src, dst, run(io, "transfercheck", src, dst, "")]

def undo(receipt):
    return [io, "restore", receipt, ""]

def status():
    phase, job, _, receipt = (journal/"copy-status").read_text().splitlines()
    return phase, job, receipt

def byte_count():
    return (journal/"copy-status").read_text().splitlines()[2]

def finish():
    # Wait on the inherited worker lock, including after injected _exit.
    signal.alarm(20)
    with (journal/"copy-lock").open("r+") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
    signal.alarm(0)
    return status()

def parked(receipt):
    return dst.parent/f".workspace-transfer-{receipt}/copy"

def held(receipt):
    return src.parent/f".workspace-transfer-{receipt}/original"

def equal(a, b):
    filecmp.clear_cache()
    assert filecmp.cmp(a, b, shallow=False), (a, b)

with src.open("wb") as f:
    f.write(b"original")
    f.seek(size-1)
    f.write(b"!")
control("filecut-"+str(src).encode().hex())
page = panel("browse-0-"+b"Downloads".hex())
assert "Move across volumes in background" in page
action = next(row.split("\t")[0] for row in page.splitlines() if row.startswith("filetransfer-"))
gate = journal/"test-gate"
os.mkfifo(gate)

@contextmanager
def paused(start):
    # The request must return before the detached worker can leave this FIFO.
    start()
    signal.alarm(20)
    with gate.open("wb", buffering=0) as writer:
        signal.alarm(0)
        try:
            yield status()
        finally:
            writer.write(b"x")

with paused(lambda: control(action, fault="transfer-pause")) as (phase, job, receipt):
    assert phase == "Verifying" and src.exists() and not dst.exists()
    cancel = f"filecancel-{job}-v{job[:20]}"
    page = panel()
    assert cancel in page and f"fileundo-{receipt}" not in page and "Transfer stopped" not in page
    run(*undo(receipt), code=1)
    run(*move(), code=1)
    other = Path("Projects/other")
    with other.open("wb") as f:
        f.truncate(33*1024**2)
    st = other.stat()
    run(io, "duplicate", other, "Downloads/other", f"{st.st_dev}:{st.st_ino}:{st.st_ctime_ns}", code=1)
    assert not list(dst.parent.glob(".workspace-copy-*"))
    control(cancel)
assert finish() == ("Cancelled", job, receipt)
assert not dst.exists() and byte_count() == f"{size} / {size} bytes"
equal(src, parked(receipt))
control("fileundo-"+receipt)
assert finish()[0] == "Restored"
assert (journal/f"{receipt}.undone").exists()
parked(receipt).unlink()
print("Detached request, copy lock, cancellation and staged recovery passed")

assert run(*move()) == "queued"
phase, moved_job, receipt = finish()
assert phase == "Moved" and not src.exists()
equal(held(receipt), dst)
run(io, "copycancel", moved_job, "", "", code=1)
with paused(lambda: run(*undo(receipt), fault="transfer-pause")) as (phase, retry, rid):
    assert byte_count() == f"{size} / {size} bytes"
    assert phase == "Undoing" and rid == receipt and retry != moved_job
    run(io, "copycancel", moved_job, "", "", code=1)
    run(io, "copycancel", retry, "", "")
assert finish()[0] == "Cancelled" and not src.exists()
equal(held(receipt), dst)
# Same-sized edit at the very last byte with the recorded mtime restored.
st = dst.stat()
for byte, expected in [(b"?", "Undoing"), (b"!", "Restored")]:
    with dst.open("r+b") as f:
        f.seek(size-1)
        f.write(byte)
    os.utime(dst, ns=(st.st_atime_ns, st.st_mtime_ns))
    assert run(*undo(receipt)) == "queued"
    phase, attempt, _ = finish()
    assert phase == expected and attempt != retry
    if byte == b"?":
        assert run(io, "copycheck", attempt, "", "") == "stopped"
        assert not src.exists() and held(receipt).exists() and dst.exists()
assert src.exists() and not dst.exists()
equal(src, parked(receipt))
parked(receipt).unlink()
print("Verified undo, cancellation scope, changed tail and retry passed")

for fault in ("full", "corrupt", "writing", "staged", "published", "held"):
    assert run(*move(), fault=fault) == "queued"
    phase, job, receipt = finish()
    assert run(io, "copycheck", job, "", "") == "stopped"
    assert "Transfer interrupted" in panel()
    assert src.exists() == (fault != "held")
    assert dst.exists() == (fault in ("published", "held"))
    if fault in ("staged", "published", "held"):
        assert run(*undo(receipt)) == "queued"
        assert finish()[0] == "Restored"
        equal(src, parked(receipt))
    else:
        assert not (journal/f"{receipt}.log").exists()
    assert src.stat().st_size == size and not dst.exists()
    # Discard only this synthetic attempt after checking its recovery state.
    parked(receipt).unlink()
# Losing the journal path must stop publication even with an intact open log.
with paused(lambda: run(*move(), fault="transfer-pause")) as (_, job, receipt):
    journal.rename("displaced")
    journal.mkdir()
with (Path("displaced")/"copy-lock").open("r+") as lock:
    signal.alarm(20)
    fcntl.flock(lock, fcntl.LOCK_EX)
    signal.alarm(0)
assert not dst.exists() and src.exists() and not list(journal.iterdir())
journal.rmdir()
Path("displaced").rename(journal)
assert run(*undo(receipt)) == "queued"
assert finish()[0] == "Restored"
equal(src, parked(receipt))
parked(receipt).unlink()
with paused(lambda: run(*move(), fault="transfer-pause")) as (_, job, receipt):
    with src.open("ab") as f:
        f.write(b"edit")
finish()
assert src.stat().st_size == size+4 and not dst.exists() and parked(receipt).exists()
print("Write failure, corruption, crash recovery and late source edit passed")
PY
