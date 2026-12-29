#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
repo=${0:A:h:h}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/archive.XXXXXXXX")
tmp=${tmp:A}
trap 'rm -r -- "$tmp" </dev/null' EXIT
export HOME=$tmp
p=$HOME/Projects
d=$HOME/Downloads
mkdir "$p" "$d"
archive() { "$repo/bin/workspace" archive "$@"; }
reject() {
  if archive "$@" >"$tmp/refused" 2>&1; then
    print -u2 "unexpected archive success: $1"; exit 1
  fi
  ! grep -q SAMPLE_CONTENT "$tmp/refused" || exit 1
}
review() {
  local preview=$(archive "$@")
  [[ $preview == Preview*'--apply --expect '* && $preview != *SAMPLE_CONTENT* ]] || exit 1
  digest=${preview##* }
  [[ ${#digest} == 64 ]] || exit 1
}
apply() {
  local result=$(archive "$@" --apply --expect "$digest")
  [[ $result == 'Published sibling '* && $result != *SAMPLE_CONTENT* ]] || exit 1
}
f="$p/A file.txt"
z=$f.zip
out="$p/A file-extracted.txt"
print 'SAMPLE_CONTENT 普通' > "$f"
review create "$f"
[[ ! -e $z ]]
reject create "$f" --apply
reject create "$f" --expect "$digest"
reject create "$f" --apply --expect "$digest" extra
reject create "$f" --apply --expect "${digest[1,63]}"
cp "$f" "$d/other.md"
reject create "$d/other.md" --apply --expect "$digest"
print 'SAMPLE_CONTENT changed' > "$f"
reject create "$f" --apply --expect "$digest"
[[ ! -e $z && ! -e $d/other.md.zip ]]
review create "$f"
"$repo/bin/workspace" feature files off >/dev/null
reject create "$f" --apply --expect "$digest"
reject create "$f"
"$repo/bin/workspace" feature files on >/dev/null
ln -s "$f" "$z"
reject create "$f" --apply --expect "$digest"
[[ -L $z ]]
unlink "$z"
apply create "$f"
reject create "$f"
review extract "$z"
[[ ! -e $out ]]
cp "$z" "$d/A file.txt.zip"
print 'x' >> "$z"
reject extract "$z" --apply --expect "$digest"
[[ ! -e $out ]]
cp "$d/A file.txt.zip" "$z"
review extract "$z"
apply extract "$z"
cmp "$f" "$out"
cmp "$z" "$d/A file.txt.zip"
reject extract "$z"
review create "$d/other.md"
apply create "$d/other.md"
review extract "$d/other.md.zip"
apply extract "$d/other.md.zip"
cmp "$d/other.md" "$d/other-extracted.md"

for name in .hidden.txt private.key.txt id_rsa.txt password.md api-key.txt secret.txt auth.json token.txt x.pem x.zip x.icloud x.app 'Café.txt' ../outside.txt; do
  print data > "$p/$name"
  reject create "$p/$name"
done
reject create "$HOME/outside.txt"
reject create "Projects/A file.txt"
reject create "$p/../Projects/A file.txt"
reject create "$p//A file.txt"
mkdir "$p/.hidden" "$p/Keys.pem" "$p/dir.txt"
for folder in .hidden Keys.pem; do
  cp "$f" "$p/$folder/x.txt"
  reject create "$p/$folder/x.txt"
done
reject create "$p/dir.txt"
ln -s "$f" "$p/link.txt"
ln -s "$p" "$d/linked"
reject create "$p/link.txt"
reject create "$d/linked/A file.txt"
ln "$f" "$d/hard.txt"
reject create "$d/hard.txt"
mkfifo "$p/pipe.txt"
reject create "$p/pipe.txt"
cp "$f" "$p/mode.txt"
chmod 4600 "$p/mode.txt"
reject create "$p/mode.txt"
printf 'a\0b' > "$p/binary.txt"
reject create "$p/binary.txt"
print data > "$p/case.txt"
print held > "$p/CASE.TXT.ZIP"
reject create "$p/case.txt"
[[ $(<"$p/CASE.TXT.ZIP") == held ]]

python3 -I -B - "$repo" "$p" <<'PY'
import importlib.util, io, os, pathlib, stat, subprocess, sys, zipfile
repo, p = map(pathlib.Path, sys.argv[1:])
spec = importlib.util.spec_from_file_location("codec", repo/"lib/workspace-archive.py")
codec = importlib.util.module_from_spec(spec)
spec.loader.exec_module(codec)
for item in (p/"A file.txt.zip", p/"A file-extracted.txt"):
    assert stat.S_IMODE(item.stat().st_mode) == 0o600
with zipfile.ZipFile(p/"A file.txt.zip") as z:
    assert z.namelist() == ["A file.txt"]
    assert z.read("A file.txt") == (p/"A file.txt").read_bytes()
(p/"large.txt").write_bytes(b"a"*(codec.LIMIT+1))
bad = p/"bad.txt.zip"
def refuse(raw):
    bad.write_bytes(raw)
    r = subprocess.run([repo/"bin/workspace","archive","extract",bad],capture_output=True)
    assert r.returncode and not (p/"bad-extracted.txt").exists()
def make(names, mode=stat.S_IFREG|0o600, extra=b"", compression=0):
    buf = io.BytesIO()
    with zipfile.ZipFile(buf,"w") as z:
        for name in names:
            info = zipfile.ZipInfo(name)
            info.external_attr = mode << 16
            info.extra = extra
            z.writestr(info,b"data",compress_type=compression)
    return buf.getvalue()
for name in ("../bad.txt", "/bad.txt", "dir/bad.txt", "a\\b", ".hidden", "secret.txt", "bad.zip"):
    refuse(make([name]))
names = ["bad.txt"]
for mode in (stat.S_IFLNK|0o600, stat.S_IFIFO|0o600, stat.S_IFREG|0o4600):
    refuse(make(names, mode))
refuse(make(names, extra=b"\x0d\x00\x03\x00abc"))
refuse(make(names, compression=zipfile.ZIP_DEFLATED))
refuse(make(names+["BAD.txt"]))
refuse(make(names+["é.txt","e\u0301.txt"]))
raw = make(names)
assert raw == codec.encode("bad.txt", b"data")
for variant in (raw[:-1], raw+b"x", raw.replace(b"data", b"DATA"), raw.replace(b"bad.txt", b"bad\0txt"),
                raw[:6]+b"\1"+raw[7:], raw[:22]+b"\xff"*4+raw[26:], codec.encode("bad.txt",raw)):
    refuse(variant)
# Synthetic Darwin flags; do not create or hydrate real cloud placeholders.
from types import SimpleNamespace
from unittest.mock import patch
with patch.object(sys, "platform", "darwin"):
    try:
        codec.resident(SimpleNamespace(st_flags=0x40000000))
    except ValueError:
        pass
    else:
        raise AssertionError
# Inject a competing creator after final review. Exercise the real OS rename.
original = codec.review
calls = 0
def race(*args):
    global calls
    result = original(*args)
    calls += 1
    if calls == 2:
        (p/"race.txt.zip").write_bytes(b"held")
    return result
(p/"race.txt").write_text("race")
args = ["create",str(p/"race.txt")]
with codec.ExitStack() as stack:
    digest = original(stack,*args)[3]
codec.review = race
try:
    codec.main(args+["--apply","--expect",digest])
except ValueError:
    pass
else:
    raise AssertionError
assert calls == 2 and (p/"race.txt.zip").read_bytes() == b"held"
assert not list(p.glob(".workspace-archive-*"))
# An edit while staging must invalidate the approval and discard the stage.
calls = 0
def edit(*args):
    global calls
    calls += 1
    if calls == 2:
        (p/"edit.txt").write_text("new")
    return original(*args)
(p/"edit.txt").write_text("old")
args = ["create",str(p/"edit.txt")]
with codec.ExitStack() as stack:
    digest = original(stack,*args)[3]
codec.review = edit
try:
    codec.main(args+["--apply","--expect",digest])
except ValueError:
    pass
else:
    raise AssertionError
assert calls == 2 and (p/"edit.txt").read_text() == "new"
assert not (p/"edit.txt.zip").exists() and not list(p.glob(".workspace-archive-*"))
PY
reject create "$p/large.txt"
print 'archive checks passed'
