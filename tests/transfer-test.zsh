#!/bin/zsh
# Simulate only the volume boundary. All writes, comparisons, fsyncs and
# exclusive renames run on disposable files using the production code.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
repo=${0:A:h:h}
ws=${WS:-$repo/.build/workstation}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/transfer.XXXXXXXX")
tmp=${tmp:A}
trap 'rm -r -- "$tmp" </dev/null' EXIT
export HOME=$tmp
root=$tmp/fixture
mkdir -p "$root/.build"
io=$root/.build/workspace-file-io
"${CC:-cc}" -O2 -Wall -Wextra -Werror -DWORKSPACE_TRANSFER_FIXTURE \
  "$repo/native/workspace-file-io.c" -o "$io"
token() { print -rn -- "$1" | od -An -tx1 | tr -d ' \n'; }
panel() { "$ws" monitor "$root" "$1" no no; }
control() { "$ws" control "$root" "$1" >/dev/null; }
reject() { if "$@" 2>/dev/null; then print -u2 "Expected rejection: $1"; exit 1; fi; }
a='Projects/Café file'
b='Downloads/Café file'
fresh() {
  export HOME=$(mktemp -d "$tmp/home.XXXXXXXX")
  mkdir -p "$HOME/Projects" "$HOME/Downloads"
  journal=$HOME/.local/share/workstation/file-ops
  src=$HOME/$a
  dst=$HOME/$b
  printf 'data\0tail\n' > "$src"
  chmod 640 "$src"
}
review() { "$io" transfercheck "$a" "$b" ""; }
move_file() { "$io" transfer "$a" "$b" "$1"; }
receipt() {
  local logs=("$journal"/*.log)
  (( $#logs == 1 ))
  id=${logs[1]:t:r}
  held=$HOME/Projects/.workspace-transfer-$id/original
  copy=$HOME/Downloads/.workspace-transfer-$id/copy
}
undo() { "$io" restore "$id" ""; }
fault() {
  local point=$1
  shift
  local -x TRANSFER_STOP=$point
  if "$@"; then exit 1; else [[ $? == 75 ]]; fi
}
fresh
if [[ $OSTYPE == darwin* ]]; then
  xattr -w user.workspace transfer "$src"
  chmod +a 'everyone deny execute' "$src"
else
  python3 -c 'import os,sys; os.setxattr(sys.argv[1],"user.workspace",b"transfer")' "$src"
fi
control "filecut-$(token "$a")"
page="browse-0-$(token Downloads)"
offer() { panel "$page" | awk -F'\t' '/^filetransfer-/{print $1}'; }
action=$(offer)
[[ $action == filetransfer-*-v* ]]
panel "$page" | grep -F 'Retain 10 bytes' >/dev/null
reject control "${action%-v*}"
mv "$HOME/Downloads" "$HOME/before"
mkdir "$HOME/Downloads"
reject control "$action"
action=$(offer)
control "$action"
receipt
[[ ! -e "$src" && -f "$held" ]]
cmp "$held" "$dst"
if [[ $OSTYPE == darwin* ]]; then
  [[ $(stat -f '%p:%m:%B' "$dst") == $(stat -f '%p:%m:%B' "$held") ]]
  [[ $(xattr -p user.workspace "$dst") == transfer ]]
  ls -le "$dst" | grep -F 'everyone deny execute' >/dev/null
else
  [[ $(stat -c '%a:%y' "$dst") == $(stat -c '%a:%y' "$held") ]]
  python3 -c 'import os,sys; assert os.getxattr(sys.argv[1],"user.workspace")==b"transfer"' "$dst"
fi
panel files | grep -F "fileundo-$id" >/dev/null
print unrelated > "$src"
reject control "fileundo-$id"
[[ $(<"$src") == unrelated ]]
mv "$src" "$HOME/collision"
mv "$dst" "$HOME/reviewed"
ln -s "$HOME/reviewed" "$dst"
reject undo
mv "$dst" "$HOME/link"
mv "$HOME/reviewed" "$dst"
control "fileundo-$id"
cmp "$src" "$copy"
[[ ! -e "$dst" && ! -e "$held" ]]
panel files | grep -F "Undo complete" >/dev/null
reject undo
print 'Transfer UI, destination replacement, attributes, conflicts and undo passed'

for point in staged published held; do
  fresh
  fault "$point" move_file "$(review)"
  receipt
  case "$point" in
    staged) [[ -f "$src" && ! -e "$dst" && -f "$copy" ]]
            print unrelated > "$dst" ;;
    published) cmp "$src" "$dst" ;;
    held) [[ ! -e "$src" ]]; cmp "$held" "$dst" ;;
  esac
  undo >/dev/null
  cmp "$src" "$copy"
  if [[ $point == staged ]]; then [[ $(<"$dst") == unrelated ]]; else [[ ! -e "$dst" ]]; fi
done
for point in restored parked; do
  fresh
  move_file "$(review)" >/dev/null
  receipt
  fault "$point" undo
  [[ -f "$src" && ! -e "$held" ]]
  undo >/dev/null
  cmp "$src" "$copy"
  [[ ! -e "$dst" ]]
done
fresh
fault writing move_file "$(review)"
[[ -f "$src" && ! -e "$dst" ]]
panel files | grep -F "Transfer stopped" >/dev/null
print 'Transfer and undo crash boundaries passed'

for change in contents mode held link parent; do
  fresh
  move_file "$(review)" >/dev/null
  receipt
  case "$change" in
    contents) printf 'edit\0tail\n' > "$dst"; touch -r "$held" "$dst" ;;
    mode) chmod 600 "$dst" ;;
    held) print changed > "$held" ;;
    link) ln "$dst" "$HOME/linked" ;;
    parent) mv "$HOME/Downloads" "$HOME/before"; ln -s "$HOME/before" "$HOME/Downloads" ;;
  esac
  reject undo
  [[ -f "$held" && -f "$dst" && ! -e "$src" ]]
done
fresh
plan=$(review)
print altered > "$src"
reject move_file "$plan"
ln -s "$src" "$dst"
reject review
mv "$dst" "$HOME/link"
ln "$src" "$HOME/hard"
reject review
fresh
mkdir "$HOME/Projects/Folder"
reject "$io" transfercheck Projects/Folder Downloads/Folder ""
print placeholder > "$HOME/Projects/file.icloud"
reject "$io" transfercheck Projects/file.icloud Downloads/file.icloud ""
python3 -c 'import sys; open(sys.argv[1],"ab").truncate(1024**3+1)' "$src"
reject review
[[ -f "$src" && ! -e "$dst" ]]
print 'Changed data, stale source, unsafe paths, links and limits passed'

fresh
# No same-volume copy fallback in the production helper.
real=$repo/.build/workspace-file-io
[[ $("$real" transfercheck "$a" "$b" "") == same ]]
reject "$real" transfer "$a" "$b" "$(review)"
[[ -f "$src" && ! -e "$dst" ]]
# Crash after a regular rename intent, then a changed file after rename.
plan=$(review)
fault move-intent "$io" move "$a" "$b" "${plan%%/*}"
receipt
undo
[[ -f "$src" && ! -e "$dst" ]]
"$io" move "$a" "$b" "${plan%%/*}"
receipt
print changed > "$dst"
reject undo
[[ $(<"$dst") == changed && ! -e "$src" ]]
print 'Production same-volume guard and rename recovery passed'

for point in full corrupt; do
  fresh
  export TRANSFER_STOP=$point
  reject move_file "$(review)"
  unset TRANSFER_STOP
  [[ -f "$src" && ! -e "$dst" ]]
  printf 'data\0tail\n' | cmp - "$src"
done
fresh
: > "$src"
move_file "$(review)" >/dev/null
receipt
undo >/dev/null
cmp "$src" "$copy"
print 'Injected write failure, corruption rejection and empty transfer passed'
fresh
fault published move_file "$(review)"
receipt
print conflict > "$src"
reject undo
[[ $(<"$src") == conflict && -f "$dst" ]]
fresh
fault held move_file "$(review)"
receipt
mv "$held:h" "$HOME/elsewhere"
ln -s "$HOME/elsewhere" "$held:h"
reject undo
[[ -f "$HOME/elsewhere/original" && ! -e "$src" && -f "$dst" ]]
fresh
fault staged move_file "$(review)"
receipt
print conflict > "$held"
reject undo
[[ $(<"$held") == conflict && -f "$src" && -f "$copy" ]]
print 'Conflicts and holding-directory replacement during recovery passed'
if [[ $OSTYPE == darwin* ]]; then
  fresh
  plan=$(review)
  chflags hidden "$src"
  reject review
  reject move_file "$plan"
  [[ -f "$src" && ! -e "$dst" ]]
  chflags nohidden "$src"
  review >/dev/null
  print 'Flagged transfer preview and execution rejected'
fi
