#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
root=${FILE_TEST_ROOT:-${0:A:h:h}}
ws=${WS:-$root/.build/workstation}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/fileops.XXXXXXXX")
tmp=${tmp:A}
trap 'rm -r -- "$tmp" </dev/null' EXIT
export HOME=$tmp
mkdir -p "$HOME/Projects/sub" "$HOME/Documents" "$HOME/Desktop" "$HOME/Pictures"
token() { print -rn -- "$1" | od -An -tx1 | tr -d ' \n'; }
panel() { "$ws" monitor "$root" "$1" no no; }
control() { "$ws" control "$root" "$1" >/dev/null; }
reject() { if control "$1" 2>/dev/null; then print -u2 "Expected rejection: $1"; exit 1; fi; }
sourcepath="Projects/sub/Café notes.txt"
src=$(token "$sourcepath")
print 'preserve me' > "$HOME/$sourcepath"
folder=$(token Projects/sub)
doc=$(token Documents)
panel "browse-0-$src" | grep -F "filetrash-$src" >/dev/null
panel "browse-0-$src" | grep -F 'File information' >/dev/null
pending=$(panel "browse-0-$src" | awk -F'\t' '/^filetrash-/{print $1}')
[[ $pending == *-v* ]]
print changed > "$HOME/$sourcepath"
reject "$pending"
print 'preserve me' > "$HOME/$sourcepath"
print 'example password=redacted' > "$HOME/Projects/sub/filter.txt"
if panel "browse-0-$(token Projects/sub/filter.txt)" | grep -F 'redacted' >/dev/null; then exit 1; fi
panel "browse-s0-$folder" | grep -F 'bytes' >/dev/null
panel "browse-t0-$folder" | grep -F 'filter.txt' >/dev/null
control "filegzip-$src"
gz=$(token "$sourcepath.gz")
reject "fileexpand-$gz"
mv "$HOME/$sourcepath" "$HOME/Projects/before"
control "fileexpand-$gz"
cmp "$HOME/$sourcepath" "$HOME/Projects/before"
reject "fileexpand-$(token Projects/sub/filter.txt)"
ln "$HOME/$sourcepath" "$HOME/Projects/other"
reject "filetrash-$src"
unlink "$HOME/Projects/other"
panel "browse-m-$folder-$(token archive)" | grep -F 'filemkdir-' >/dev/null
control "filemkdir-$folder-$(token archive)"
[[ -d "$HOME/Projects/sub/archive" ]]
reject "filemkdir-$folder-$(token ../escape)"
control "filepin-$folder"
panel files | grep -F 'Favorite' >/dev/null
control "filepin-$folder"
attr=0
if [[ $OSTYPE == darwin* ]]; then
  /usr/bin/xattr -w user.workspace test "$HOME/$sourcepath"
  chmod +a 'everyone deny execute' "$HOME/$sourcepath"
  attr=2
elif command -v python3 >/dev/null && python3 -c 'import os,sys; os.setxattr(sys.argv[1],"user.workspace",b"test")' "$HOME/$sourcepath" 2>/dev/null; then
  attr=1
fi
control "fileduplicate-$src"
if [[ $attr == 2 ]]; then
  [[ $(/usr/bin/xattr -p user.workspace "$HOME/Projects/sub/Copy of Café notes.txt") == test ]]
  ls -le "$HOME/Projects/sub/Copy of Café notes.txt" | grep -F 'everyone deny execute' >/dev/null
  print 'Extended attribute and ACL preserved'
elif [[ $attr == 1 ]]; then
  python3 -c 'import os,sys; assert os.getxattr(sys.argv[1],"user.workspace")==b"test"' "$HOME/Projects/sub/Copy of Café notes.txt"
  print 'Extended attribute preserved'
fi
cmp "$HOME/$sourcepath" "$HOME/Projects/sub/Copy of Café notes.txt"
reject "fileduplicate-$src"
control "filestage-$src"
panel "browse-0-$doc" | grep -F "filepaste-$src-$doc" >/dev/null
control "filepaste-$src-$doc"
cmp "$HOME/$sourcepath" "$HOME/Documents/Café notes.txt"
reject "filemove-$src-$doc"
reject "filerename-$src-$(token .env)"
reject "filerename-$src-$(token nested/name)"
ln -s "$HOME/Documents" "$HOME/Projects/link"
reject "filemove-$src-$(token Projects/link)"
reject "filetrash-$(token 'Projects/link/Café notes.txt')"
undo_id() { panel files | awk -F'\t' '/^fileundo-/{print $1;exit}'; }
# On a case-insensitive volume, existence alone cannot verify either spelling.
case_src=Projects/sub/Report.txt
print first > "$HOME/$case_src"
case_page="browse-n-$(token "$case_src")-$(token REPORT.txt)"
case_action() { panel "$case_page" | awk -F'\t' '/^filerename-/{print $1}'; }
pending=$(case_action)
[[ $pending == *-v* ]]
print updated > "$HOME/$case_src"
reject "$pending"
control "$(case_action)"
ls -1 "$HOME/Projects/sub" | grep -Fx REPORT.txt >/dev/null
control "$(undo_id)"
ls -1 "$HOME/Projects/sub" | grep -Fx Report.txt >/dev/null
[[ $(<"$HOME/$case_src") == updated && -z $(undo_id) ]]
rename=$(panel "browse-n-$src-$(token revised.txt)" | awk -F'\t' '/^filerename-/{print $1}')
[[ $rename == *-v* ]]
control "$rename"
[[ ! -e "$HOME/$sourcepath" && -f "$HOME/Projects/sub/revised.txt" ]]
control "$(undo_id)"
reject "filetrash-$(token 'Documents/Café notes.txt')"
control "filemove-$src-$(token Desktop)"
[[ -f "$HOME/Desktop/Café notes.txt" ]]
control "$(undo_id)"
control "filetrash-$src"
[[ ! -e "$HOME/$sourcepath" ]]
undo=$(undo_id)
print another >"$HOME/$sourcepath"
reject "$undo"
[[ $(<"$HOME/$sourcepath") == another ]]
mv "$HOME/$sourcepath" "$HOME/Projects/newer"
control "$undo"
[[ $(<"$HOME/$sourcepath") == "preserve me" ]]
reject "$undo"
reject "filetrash-$(token dotfiles/README.md)"
reject "filetrash-$folder"

# Browsing an empty folder offers a narrow, reversible operation. Even hidden
# entries make it nonempty and invalidate any outstanding confirmation.
empty=Projects/sub/archive
empty_id=$(token "$empty")
folder_trash=$(panel "browse-0-$empty_id" | awk -F'\t' '/^filetrash-/{print $1}')
[[ "$folder_trash" == *-v* ]]
print secret >"$HOME/$empty/.hidden"
reject "$folder_trash"
reject "filetrash-$empty_id"
reject "filerename-$empty_id-$(token Changed)"
if panel "browse-0-$empty_id" | grep -F 'Rename empty folder' >/dev/null; then exit 1; fi
unlink "$HOME/$empty/.hidden"
mkdir -p "$HOME/Downloads" "$HOME/Projects/Blank.app"
reject "filetrash-$(token Downloads)"
reject "filetrash-$(token Projects/Blank.app)"
panel "browse-n-$empty_id-$(token Archive)" | grep -F 'Rename empty folder' >/dev/null
control "filerename-$empty_id-$(token Archive)"
ls "$HOME/Projects/sub" | grep -Fx Archive >/dev/null
control "$(undo_id)"
ls "$HOME/Projects/sub" | grep -Fx archive >/dev/null
control "filecut-$empty_id"
download_id=$(token Downloads)
move_id=$(panel "browse-0-$download_id" | awk -F'\t' '/^filemove-/{print $1}')
[[ "$move_id" == *-v* ]]
control "$move_id"
[[ ! -e "$HOME/$empty" && -d "$HOME/Downloads/archive" ]]
print data > "$HOME/Downloads/archive/new"
reject "$(undo_id)"
[[ -f "$HOME/Downloads/archive/new" ]]
unlink "$HOME/Downloads/archive/new"
control "$(undo_id)"
control "filetrash-$empty_id"
[[ ! -e "$HOME/$empty" ]]
control "$(undo_id)"
[[ -d "$HOME/$empty" ]]
panel "browse-m-$folder-$(token archive)" | grep -F 'Name already in use' >/dev/null
control "filestage-$src"
panel "browse-0-$doc" | grep -F 'Name already in use' >/dev/null

# Bounded large copies preserve data and mode. Archive limits stay unchanged.
large=Projects/sub/large.bin
dd if=/dev/zero of="$HOME/$large" bs=1048576 count=17 2>/dev/null
print end >>"$HOME/$large"
chmod 0640 "$HOME/$large"
large_id=$(token "$large")
control "fileduplicate-$large_id"
copy="$HOME/Projects/sub/Copy of large.bin"
cmp "$HOME/$large" "$copy"
[[ $(ls -ld "$copy" | cut -c 1-10) == '-rw-r-----' ]]
reject "filegzip-$large_id"
[[ ! -e "$HOME/$large.gz" ]]
print 'Workstation file operations passed'

# A recursive review is explicit, metadata-only and invalidated by edits to
# nested files, including changes that leave the parent directory untouched.
tree=Projects/inbox
tree_id=$(token "$tree")
mkdir -p "$HOME/$tree/items"
print original > "$HOME/$tree/items/note.txt"
review() { panel "browse-tree-$tree_id"; }
review | grep -F '2 entries' >/dev/null
pending=$(review | awk -F'\t' '/^filetrash-/{print $1}')
[[ $pending == *-v* ]]
reject "filetrash-$tree_id"
print revised > "$HOME/$tree/items/note.txt"
reject "$pending"
ln -s "$HOME/Documents" "$HOME/$tree/items/linked"
review | grep -F 'Folder unavailable for edits' >/dev/null
unlink "$HOME/$tree/items/linked"
mkdir "$HOME/$tree/items/Hidden.app"
review | grep -F 'Folder unavailable for edits' >/dev/null
rmdir "$HOME/$tree/items/Hidden.app"
print sample > "$HOME/$tree/items/.private"
review | grep -F 'Folder unavailable for edits' >/dev/null
unlink "$HOME/$tree/items/.private"
rename=$(panel "browse-n-$tree_id-$(token Revised)" | awk -F'\t' '/^filerename-/{print $1}')
control "$rename"
[[ $(<"$HOME/Projects/Revised/items/note.txt") == revised ]]
control "$(undo_id)"
control "$(review | awk -F'\t' '/^filecut-/{print $1}')"
move_id=$(panel "browse-0-$download_id" | awk -F'\t' '/^filemove-/{print $1}')
control "$move_id"
[[ $(<"$HOME/Downloads/inbox/items/note.txt") == revised ]]
control "$(undo_id)"
control "$(review | awk -F'\t' '/^filetrash-/{print $1}')"
[[ ! -e "$HOME/$tree" ]]
control "$(undo_id)"
[[ $(<"$HOME/$tree/items/note.txt") == revised ]]
print 'Confirmed folder moves, workspace Trash and recovery passed'

# A large copy returns before publishing its destination. Exercise the
# asynchronous channel without requiring developer tools or network access.
async=Projects/sub/async.bin
async_copy="$HOME/Projects/sub/Copy of async.bin"
dd if=/dev/zero of="$HOME/$async" bs=1048576 count=33 2>/dev/null
print tail >>"$HOME/$async"
control "fileduplicate-$(token "$async")"
progress="$HOME/.local/share/workstation/file-ops/copy-status"
wait_copy() {
  local i
  for i in {1..300}; do
    [[ -f $progress && $(head -n 1 "$progress") == "$1" ]] && return 0
    sleep .05
  done
  cat "$progress" >&2
  return 1
}
wait_copy Copied
cmp "$HOME/$async" "$async_copy"
panel files | grep -F 'Last copy' >/dev/null
job=$(sed -n 2p "$progress")
reject "filecancel-$job-v${job[1,20]}"
print 'Background file copy and stale cancellation passed'

# Simulate a worker crash after writing a private scratch file. The recorded
# inode must match before offering recovery, even after a same-name swap.
journal=$HOME/.local/share/workstation/file-ops
staging="$HOME/Projects/sub/.workspace-copy-12345"
print 'unfinished' > "$staging"
if [[ $OSTYPE == darwin* ]]; then
  identity=$(stat -f '%d %i' "$staging")
else
  identity=$(stat -c '%d %i' "$staging")
fi
printf '%s\n%s\n%s\n%s' "$job" 'Projects/sub/Copy of async.bin' "${staging:t}" "$identity" > "$journal/copy-intent"
mv "$journal/copy-status" "$journal/old-status"
cleanup_id=$(panel files | awk -F'\t' '/^filecleanup-/{ print $1 }')
[[ $cleanup_id == filecleanup-* ]]
mv "$staging" "$staging.kept"
print 'other' > "$staging"
reject "$cleanup_id"
[[ $(<"$staging") == other ]]
unlink "$staging"
mv "$staging.kept" "$staging"
park="$HOME/Projects/sub/.workspace-interrupted-$job"
print conflict > "$park"
reject "$cleanup_id"
[[ $(<"$park") == conflict ]]
mv "$park" "$HOME/conflict"
control "$cleanup_id"
[[ $(<"$park") == unfinished ]]
[[ ! -e "$staging" && ! -e "$journal/copy-intent" ]]
cmp "$HOME/$async" "$async_copy"
print 'Interrupted copy cleanup preserved original and destination'

# Exercise the desktop handoff only inside an isolated home. Never launch
# a real viewer or touch a system user's Trash in the test suite.
export XDG_DATA_HOME="$HOME/.local/share"
handoff="$HOME/Projects/With spaces #1.txt"
print scratch > "$handoff"
handoff_id=$(token 'Projects/With spaces #1.txt')
handoff_page() { panel "browse-0-$handoff_id"; }
if [[ $OSTYPE == darwin* ]]; then
  handoff_page | grep -F 'Open with TextEdit' >/dev/null
  ql=$(handoff_page | awk -F'\t' '/^filequicklook-/{print $1}')
  [[ -n $ql ]]
  print replaced >"$handoff"
  reject "$ql"
  reject "filedesktoptrash-$handoff_id"
  print unrelated > "$HOME/Projects/preview.pdf"
  panel "browse-0-$(token Projects/preview.pdf)" | grep -F 'Open with Preview' >/dev/null
  print 'Viewer choices and stale Quick Look rejection passed'
elif [[ $OSTYPE == linux* ]]; then
  command_id=$(handoff_page | awk -F'\t' '/^filedesktoptrash-/{print $1}')
  [[ -n $command_id ]]
  reject "filedesktoptrash-$handoff_id"
  print revised > "$handoff"
  reject "$command_id"
  command_id=$(handoff_page | awk -F'\t' '/^filedesktoptrash-/{print $1}')
  trash="$XDG_DATA_HOME/Trash"
  mkdir -p "$HOME/other"
  ln -s "$HOME/other" "$trash"
  reject "$command_id"
  unlink "$trash"
  [[ -f $handoff ]]
  mkdir -p "$trash/files"
  print retained > "$trash/files/With spaces #1.txt"
  control "$command_id"
  [[ ! -e "$handoff" && $(<"$trash/files/With spaces #1.txt") == retained ]]
  [[ $(<"$trash/files/With spaces #1.txt.1") == revised ]]
  grep -F '/Projects/With%20spaces%20%231.txt' "$trash/info/With spaces #1.txt.1.trashinfo" >/dev/null
  grep -q '^DeletionDate=' "$trash/info/With spaces #1.txt.1.trashinfo"
  print 'Desktop Trash, URI escaping and no overwrite passed'
fi

# A folder copy stages the complete reviewed tree before publication.
# Copy controls are unavailable for over-budget or unsafe trees.
get_id() { panel "$1" | awk -F'\t' -v op="$2-" 'index($1,op)==1 {print $1}'; }
cp_src=Projects/collection
cp_id=$(token "$cp_src")
mkdir -p "$HOME/$cp_src/inner/sub folder"
print one > "$HOME/$cp_src/inner/note.txt"
print two > "$HOME/$cp_src/inner/sub folder/Café.txt"
chmod 0750 "$HOME/$cp_src/inner"
if [[ $OSTYPE == darwin* ]]; then
  /usr/bin/xattr -w user.workspace tree "$HOME/$cp_src/inner"
  chmod +a 'everyone deny execute' "$HOME/$cp_src/inner/note.txt"
fi
stale=$(get_id "browse-tree-$cp_id" fileduplicate)
[[ -n $stale ]]
print updated > "$HOME/$cp_src/inner/note.txt"
reject "$stale"
reject "fileduplicate-$cp_id"
[[ ! -e "$HOME/Projects/Copy of collection" ]]
dup=$(get_id "browse-tree-$cp_id" fileduplicate)
control "$dup"
reject "$dup"
dup_path="$HOME/Projects/Copy of collection"
cmp "$HOME/$cp_src/inner/sub folder/Café.txt" "$dup_path/inner/sub folder/Café.txt"
cmp "$HOME/$cp_src/inner/note.txt" "$dup_path/inner/note.txt"
[[ $(ls -ld "$dup_path/inner" | cut -c 1-10) == 'drwxr-x---' ]]
if [[ $OSTYPE == darwin* ]]; then
  [[ $(/usr/bin/xattr -p user.workspace "$dup_path/inner") == tree ]]
  ls -le "$dup_path/inner/note.txt" | grep -F 'everyone deny execute' >/dev/null
fi
control "$(get_id "browse-tree-$cp_id" filestage)"
paste=$(get_id "browse-0-$(token Downloads)" filepaste)
[[ -n $paste ]]
reject "filepaste-$cp_id-$(token Projects/collection/inner)-${paste##*-}"
control "$paste"
cmp "$HOME/$cp_src/inner/note.txt" "$HOME/Downloads/collection/inner/note.txt"
mv "$HOME/$large" "$HOME/$cp_src/large"
[[ -z $(get_id "browse-tree-$cp_id" fileduplicate) ]]
[[ -z $(get_id "browse-tree-$cp_id" filestage) ]]
# Bound descriptor use independently of the number of siblings.
mkdir "$HOME/Projects/wide"
for i in {1..256}; do print "$i" > "$HOME/Projects/wide/$i"; done
wide_page="browse-tree-$(token Projects/wide)"
wide_cmd=$(get_id "$wide_page" fileduplicate)
(ulimit -n 96; control "$wide_cmd")
[[ $(<"$HOME/Projects/Copy of wide/256") == 256 ]]
print final > "$HOME/Projects/wide/257"
[[ -z $(get_id "$wide_page" fileduplicate) ]]
print 'Reviewed local folder duplication, clipboard paste and budget checks passed'

# Select files from multiple locations, preview every destination and refuse
# a changed source, stale selection or conflict before moving either file.
one=Projects/Alpha.txt
two=Downloads/Bêta.txt
print first >"$HOME/$one"
print second >"$HOME/$two"
mark() { control "$(get_id "browse-0-$(token "$1")" filemark)"; }
mark "$one"
mark "$two"
batch="browse-n-$(token selection)"
panel files | grep -F 'Review 2 selected files' >/dev/null
batch_id() { get_id "$batch-$(token 'New ')" filebatch; }
pending=$(batch_id)
[[ $pending == filebatch-* ]]
mark "$two"
reject "$pending"
mark "$two"
print revised >"$HOME/$two"
reject "$pending"
[[ -e "$HOME/$one" && -e "$HOME/$two" && -z $(batch_id) ]]
mark "$two"
mark "$two"
pending=$(batch_id)
print kept >"$HOME/Downloads/New Bêta.txt"
[[ -z $(batch_id) ]]
reject "$pending"
[[ -e "$HOME/$one" && $(<"$HOME/Downloads/New Bêta.txt") == kept ]]
unlink "$HOME/Downloads/New Bêta.txt"
control "$(batch_id)"
[[ $(<"$HOME/Projects/New Alpha.txt") == first && $(<"$HOME/Downloads/New Bêta.txt") == revised ]]
reject "$pending"
control "$(undo_id)"
control "$(undo_id)"
[[ $(<"$HOME/$one") == first && $(<"$HOME/$two") == revised ]]
mark "$one"
control "$(get_id "$batch" fileclear)"
[[ -z $(get_id "$batch" fileclear) ]]
print 'Multi-selection, batch prefix preview, stale rejection and individual undo passed'

# Inject a second-item failure after preflight. The previously moved item must
# go back through normal identity-checked restore, never overwrite a caller.
mark "$one"
mark "$two"
pending=$(batch_id)
export REAL_FILE_HELPER=$root/.build/workspace-file-io
root_backup=$root
root=$tmp/injected
mkdir -p "$root/.build"
cat >"$root/.build/workspace-file-io" <<'SH'
#!/bin/sh
if [ "$1" = batchmove ] && [ "$2" = "Downloads/Bêta.txt" ]; then exit 1; fi
exec "$REAL_FILE_HELPER" "$@"
SH
chmod 0700 "$root/.build/workspace-file-io"
reject "$pending"
root=$root_backup
[[ $(<"$HOME/$one") == first && $(<"$HOME/$two") == revised ]]
[[ ! -e "$HOME/Projects/New Alpha.txt" && ! -e "$HOME/Downloads/New Bêta.txt" ]]
[[ -z $(undo_id) && -z $(batch_id) ]]
control "$(get_id "$batch" fileclear)"
print "Interrupted batch rollback passed"

# Compile the macOS handoff with a fixture-only, exclusive rename transport.
# It never calls the live Trash API. Identity binding, file references, receipts
# and no-overwrite restore use the same functions as the production build.
if [[ $OSTYPE == darwin* ]]; then
  fixture=$tmp/macfixture
  mkdir -p "$fixture/.build" "$HOME/.Trash"
  "${CC:-cc}" -DWORKSPACE_TRASH_FIXTURE -x objective-c -framework Foundation \
    -O2 -Wall -Wextra "${0:A:h:h}/native/workspace-file-io.c" -o "$fixture/.build/workspace-file-io"
  root_backup=$root
  root=$fixture
  print 'retain' >"$HOME/.Trash/fixture-renamed.txt"
  handoff_item=$(get_id "browse-0-$handoff_id" filedesktoptrash)
  [[ -n $handoff_item ]]
  reject "$handoff_item"
  [[ -f "$handoff" && $(<"$HOME/.Trash/fixture-renamed.txt") == retain && -z $(undo_id) ]]
  unlink "$HOME/.Trash/fixture-renamed.txt"
  print changed > "$handoff"
  reject "$handoff_item"
  control "$(get_id "browse-0-$handoff_id" filedesktoptrash)"
  [[ ! -e "$handoff" && $(<"$HOME/.Trash/fixture-renamed.txt") == changed ]]
  panel files | grep -F 'Restore from macOS Trash' >/dev/null
  restore=$(undo_id)
  print unrelated > "$handoff"
  reject "$restore"
  [[ $(<"$handoff") == unrelated ]]
  unlink "$handoff"
  mv "$HOME/.Trash/fixture-renamed.txt" "$HOME/.Trash/moved-again"
  print another > "$HOME/.Trash/fixture-renamed.txt"
  control "$restore"
  [[ $(<"$handoff") == changed && $(<"$HOME/.Trash/fixture-renamed.txt") == another ]]
  reject "$restore"
  unlink "$HOME/.Trash/fixture-renamed.txt"
  control "$(get_id "browse-0-$handoff_id" filedesktoptrash)"
  print modified > "$HOME/.Trash/fixture-renamed.txt"
  reject "$(undo_id)"
  [[ ! -e "$handoff" && $(<"$HOME/.Trash/fixture-renamed.txt") == modified ]]
  root=$root_backup
  print 'macOS Trash fixture, changed source and identity-bound undo passed'
fi
