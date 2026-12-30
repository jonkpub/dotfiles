#!/bin/zsh
# Disposable Finder / user.xdg.tags fixtures, never the caller's own files.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
root=${0:A:h:h}
export WS=${WS:-$root/.build/workstation}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/search.XXXXXXXX")
export HOME=${tmp:A}
trap 'chmod 700 "$HOME/Projects/demo" 2>/dev/null || true; rm -r -- "$tmp" </dev/null' EXIT
catalog() { "$root/bin/workspace-search" "$@"; }
lookup() { "$WS" monitor "$root" files no no "$1"; }
dbq() { sqlite3 -batch -bail -init /dev/null "$HOME/.local/share/dev-stack/search.db" "$1"; }
settags() {
  python3 - "$@" <<'PY'
import os, plistlib, subprocess, sys
file, *tags = sys.argv[1:]
if sys.platform == 'darwin':
    data = plistlib.dumps([tag + '\n4' for tag in tags], fmt=plistlib.FMT_BINARY)
    subprocess.run(['/usr/bin/xattr','-wx','com.apple.metadata:_kMDItemUserTags',data.hex(),file],check=True)
else:
    os.setxattr(file,'user.xdg.tags',', '.join(tags).encode())
PY
}
cd "$HOME"
folder=Projects/demo
file="$folder/group/Report's copy.md"
mkdir -p "$folder/group" Projects/other
print fixture > "$file"
print fixture > Projects/other/unapproved.md
print fixture > "$folder/.hidden"
ln -s "$HOME/Projects/other/unapproved.md" "$folder/link.md"
for target in "$file" Projects/other/unapproved.md "$folder/.hidden"; do
  settags "$target" "Review group" "uniquelabel"
done
catalog add "$folder"
catalog add Projects/other
[[ $(lookup tag:uniquelabel) == *'No current matches'* ]]
[[ $(catalog tags-status "$folder") == *disabled ]]
if catalog tags-on "$folder/group" 2>/dev/null; then exit 1; fi
catalog tags-on "$folder"
[[ $(catalog tags-status "$folder") == *enabled ]]
[[ $(catalog tags-status Projects/other) == *disabled ]]
result=$(lookup 'tag:REVIEW group')
[[ $result == *"$file"* && $result != *unapproved* && $result != *.hidden* && $result != *link.md* ]]
[[ $(lookup tag:review) == *'No current matches'* ]]
[[ $(dbq 'SELECT sum(length(body)) FROM catalog') == 0 ]]
if LC_ALL=C grep -aq uniquelabel "$HOME/.local/share/dev-stack/search.db"; then exit 1; fi
catalog save reviewed 'tag:Review group'
[[ $(lookup saved:reviewed) == *"$file"* ]]
catalog tag "$file" uniquelabel
[[ $(lookup tag:uniquelabel | grep -c 'browse-') == 1 ]]
catalog tags-off "$folder"
[[ $(lookup saved:reviewed) == *'No current matches'* ]]
[[ $(lookup 'tag:Review group') == *'No current matches'* ]]
[[ $(lookup tag:uniquelabel) == *"$file"* ]]
catalog tags-on "$folder"
settags "$file" Revised
[[ $(lookup tag:uniquelabel) == *'No current matches'* ]]
catalog refresh
[[ $(lookup tag:revised) == *"$file"* ]]
if [[ $OSTYPE == darwin* ]]; then
  # Simulate eviction without making a cloud document. Compile only this
  # synthetic adapter with a stat shim; the production helper has no override.
  mkdir -p sim/.build
  cat > sim/flags.h <<'C'
#include <string.h>
#include <sys/stat.h>
static int fixture_stat(int d, const char *p, struct stat *s, int flags) {
    int rc = fstatat(d,p,s,flags);
    if (!rc && !strcmp(p,"Report's copy.md")) s->st_flags |= SF_DATALESS;
    return rc;
}
#define fstatat fixture_stat
C
  "${CC:-cc}" -std=c11 -include sim/flags.h "$root/native/search-tags.c" -framework CoreFoundation -o sim/.build/search-tags
  catalog tag "$file" local
  for query in index:Report tag:local tag:revised; do
    [[ $("$WS" monitor "$HOME/sim" files no no "$query") == *'No current matches'* ]]
  done
  if "$WS" search-index "$HOME/sim" tag "$file"$'\t'blocked 2>/dev/null; then exit 1; fi
  "$WS" search-index "$HOME/sim" refresh "$folder"
  [[ $(dbq "SELECT count(*) FROM catalog WHERE scope='Projects/demo'") == 0 ]]
  [[ $(dbq 'SELECT count(*) FROM search_tags') == 0 ]]
  catalog refresh
  [[ $(lookup tag:revised) == *"$file"* ]]
  # A filename hint cannot override explicit false or an integer posing as true.
  python3 - "$folder" <<'PY'
import pathlib, plistlib, subprocess, sys
for name, value in [('Screenshot false.png',False), ('Screenshot wrong.png',1)]:
    file = pathlib.Path(sys.argv[1])/name
    file.touch()
    subprocess.run(['/usr/bin/xattr','-wx','com.apple.metadata:kMDItemIsScreenCapture',
                    plistlib.dumps(value,fmt=plistlib.FMT_BINARY).hex(),file],check=True)
PY
  catalog refresh
  [[ $(lookup shots:) == *'No current matches'* ]]
fi
chmod 111 "$folder/group"
[[ $(lookup tag:revised) == *'No current matches'* ]]
chmod 700 "$folder/group"
ln "$file" Projects/other/alias
[[ $(lookup tag:revised) == *'No current matches'* ]]
rm Projects/other/alias
catalog refresh
chmod 000 "$file"
[[ $(lookup tag:revised) == *'No current matches'* ]]
chmod 600 "$file"
catalog refresh
mv "$folder" Projects/original
mkdir "$folder"
[[ $(lookup tag:revised) == *'No current matches'* ]]
catalog refresh "$folder"
rmdir "$folder"
mv Projects/original "$folder"
catalog refresh "$folder"
[[ $(catalog tags-status "$folder") == *disabled ]]
[[ $(lookup tag:revised) == *'No current matches'* ]]
catalog tags-on "$folder"
[[ $(lookup tag:revised) == *"$file"* ]]
catalog remove "$folder"
catalog add "$folder"
[[ $(lookup tag:revised) == *'No current matches'* ]]
token=50726f6a656374732f64656d6f
consent() { "$WS" monitor "$root" "browse-index-$token" no no | awk -F '\t' '$1 ~ /^readtags-/{print $1}'; }
old=$(consent)
[[ $old == readtags-${token}09* ]]
catalog remove "$folder"
mv "$folder" Projects/previous
mkdir "$folder"
catalog add "$folder"
if "$WS" control "$root" "$old" 2>/dev/null; then exit 1; fi
if "$WS" control "$root" "readtags-$token" 2>/dev/null; then exit 1; fi
[[ $(catalog tags-status "$folder") == *disabled ]]
"$WS" control "$root" "$(consent)"
[[ $(catalog tags-status "$folder") == *enabled ]]
"$WS" control "$root" "stoptags-$token"
[[ $(catalog tags-status "$folder") == *disabled ]]
print 'Filesystem tags, approval, snapshot checks and revocation passed'
