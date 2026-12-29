#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
root=${FILE_TEST_ROOT:-${0:A:h:h}}
ws=${WS:-$root/.build/workstation}
tmp=$(mktemp -d)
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
