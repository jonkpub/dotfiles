#!/bin/zsh
# Run against an integrated CLI; isolate the fault-injection helper and HOME.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
root=${0:A:h:h}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/notes.XXXXXXXX")
tmp=${tmp:A}
trap 'rm -rf -- "$tmp" </dev/null' EXIT
export HOME=$tmp/home
mkdir -p "$HOME/Projects/demo" "$HOME/Downloads" "$tmp/app/bin" "$tmp/app/.build"
cp "${WS:-$root/.build/workstation}" "$tmp/app/.build/workstation"
cp "${NOTES_CLI:-$root/bin/workspace}" "$tmp/app/bin/workspace"
"${CC:-cc}" -O2 -Wall -Wextra -Werror -DWORKSPACE_NOTES_FIXTURE \
  "$root/native/workspace-notes.c" -o "$tmp/app/.build/workspace-notes"
cd "$tmp/app"
python3 -I - <<'PY'
from pathlib import Path
import os, signal, subprocess, hashlib

home = Path.home()
rel = 'Projects/demo/Café file.txt'
src = home / rel
src.write_bytes(b'unchanged')
original = src.stat()
base = home / '.local/share/workstation'
store = base / 'file-notes'
off = base / 'features/files.off'
first = 'draft ☕\nsecond line\n'.encode()

def run(op, data=b'', path=rel, ok=True):
    p = subprocess.run(['bin/workspace','note',op,path], input=data, capture_output=True, timeout=8)
    assert (p.returncode == 0) == ok and not (first in p.stderr), op
    if op != 'show' or not ok: assert not p.stdout
    return p.stdout

run('show',ok=False)
for data in [b'', b' \n', b'\xff', b'a\0b', b'\x1b[2J', b'z'*1025]:
    run('set',data,ok=False)
assert not store.exists()
run('set',first,str(src))
record, = store.iterdir()
assert store.stat().st_mode & 0o777 == 0o700 and record.stat().st_mode & 0o777 == 0o600
assert run('show') == first
run('set',b'x'*1024)
run('undo')
assert run('show') == first
run('undo',ok=False)
run('clear')
assert not run('show')
run('undo')
assert run('show') == first
down = home/'Downloads/item'
down.touch()
run('set',b'download',str(down))
run('undo',path=str(down))
assert not run('show',path=str(down))
assert src.stat().st_ctime_ns == original.st_ctime_ns and src.read_bytes()==b'unchanged'

def refused():
    for op in ['show','clear','undo','set']:
        run(op,b'rejected',ok=False)

for path in ['Documents/n', 'Projects/demo', 'Projects/../Downloads/item', 'Projects/.hidden',
             'Projects/api_token', 'Projects/demo/link']:
    item = home/path
    if path.endswith('link'): item.symlink_to(src)
    elif '..' not in path and not item.exists():
        item.parent.mkdir(exist_ok=True)
        item.touch()
    run('set',first,path,False)
off.parent.mkdir()
off.touch()
refused()
off.unlink()
store.chmod(0o755)
refused()
store.chmod(0o700)
record.chmod(0o644)
refused()
record.chmod(0o600)
other = home/'other'
os.link(record,other)
refused()
other.unlink()
record.rename(other)
record.symlink_to(other)
refused()
record.unlink()
record.write_bytes(b'wrong\nbinding\n41\n-')
refused()
other.replace(record)
saved = record.read_bytes()

# Freeze after staging, before revalidation. Drive the helper directly so
# waitpid observes the exact point without timing assumptions or user data.
s = src.stat()
sig = f'{s.st_dev}:{s.st_ino}:{s.st_size}:{s.st_mtime_ns}:{s.st_ctime_ns}:{s.st_mode}'
key = hashlib.sha256(f'{rel}\n{sig}'.encode()).hexdigest()
assert record.name == key
def race(change,restore):
    p = subprocess.Popen(['.build/workspace-notes','clear',key,rel,sig],
        env=dict(os.environ,NOTES_PAUSE='1'), stdout=subprocess.PIPE)
    _,status = os.waitpid(p.pid,os.WUNTRACED)
    assert os.WIFSTOPPED(status)
    try:
        change()
        p.send_signal(signal.SIGCONT)
        assert p.wait(timeout=4)!=0 and not p.stdout.read()
    finally:
        if p.poll() is None: p.kill(); p.wait()
        restore()
    assert record.read_bytes()==saved and not list(store.glob('.draft-*'))

race(off.touch,off.unlink)
race(lambda:src.parent.chmod(0o100),lambda:src.parent.chmod(0o700))
held = base/'held'
outside = home/'outside'
outside.mkdir()
race(lambda:(store.rename(held),store.symlink_to(outside)),
     lambda:(store.unlink(),held.rename(store)))
assert not list(outside.iterdir())
race(lambda:(store.rename(held),store.mkdir()),
     lambda:(store.rmdir(),held.rename(store)))
race(lambda:(src.rename(other),src.touch()),lambda:(src.unlink(),other.rename(src)))
src.chmod(0)
refused()
src.chmod(0o600)
os.link(src,other)
refused()
other.unlink()
src.write_bytes(b'replacement')
for op in ['show','clear','undo']: run(op,ok=False)
assert record.read_bytes()==saved
PY
