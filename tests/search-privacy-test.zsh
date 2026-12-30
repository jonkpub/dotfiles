#!/bin/zsh
# Disposable roots. No paths from the real user's home are indexed.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
root=${0:A:h:h}
export WS=${WS:-$root/.build/workstation}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/search.XXXXXXXX")
export HOME=${tmp:A}
trap 'rm -r -- "$tmp" </dev/null' EXIT
repo="$HOME/dotfiles"
db="$HOME/.local/share/dev-stack/search.db"
catalog() { "$WS" search-index "$repo" "$@"; }
lookup() { "$WS" monitor "$repo" files no no "$1"; }
dbq() { sqlite3 -batch -bail -init /dev/null "$db" "$1"; }
mkdir -p "$repo/core"/{generated,.build,build} "$repo/docs"/{.drafts,coverage} "$HOME/Projects/demo"
mkdir -p "$repo/.build"
cp "$root/.build/search-tags" "$repo/.build/"
cd "$repo"
print 'filenamesonly' > core/engine.blood
print 'filenamesonly' > docs/engine.md
print 'unapproved' > "$HOME/Projects/demo/engine-outside.md"
for name in core/{generated/code,generated,notes.generated,build/code,.build/code}.blood docs/{.drafts/private,coverage/report,.hidden}.md; do
  print 'excluded' > "$name"
done
catalog add dotfiles/core
catalog add dotfiles/docs
[[ $(catalog status) == '2 locations, 2 files, 0 text locations' ]]
[[ $(dbq 'SELECT sum(length(body)) FROM catalog') == 0 ]]
[[ $(lookup index:engine) == *engine.md*engine.blood* ]]
[[ $(lookup engine) == $(lookup index:engine) && $(lookup engine) != *engine-outside* ]]
[[ $(lookup text:filenamesonly) == *'No current matches'* ]]
if catalog add dotfiles/core/generated 2>/dev/null; then exit 1; fi
# New contents at a replaced path never inherit a previous approval.
mv docs original
mkdir docs
print 'private' > docs/replacement.md
catalog refresh
[[ $(lookup index:replacement) == *'No current matches'* ]]
[[ $(dbq "SELECT count(*) FROM catalog WHERE scope='dotfiles/docs'") == 0 ]]
if catalog watch-path dotfiles/docs 2>/dev/null; then exit 1; fi
mv docs other
mv original docs
catalog refresh dotfiles/docs
[[ $(lookup index:engine) == *engine.md* ]]
cd "$HOME/Projects/demo"
print 'clearmarker Password = placeholder' > normal.md
print 'clearmarker API-KEY: placeholder' > other.txt
print 'clearmarker' > hidden.md
ln hidden.md linked.md
print 'reconcilemarker' > annual.md
print 'ordinary' > xannual
print 'ordinary' > annualmeeting
touch -t 201909012130 annual.md
catalog add-text Projects/demo
[[ $(lookup text:clearmarker) == *'No current matches'* ]]
[[ $(lookup index:annual) == *annual.md*annualmeeting*xannual* ]]
[[ $(lookup before:2020-01-01) == *annual.md* ]]
[[ $(lookup after:2020-01-01) != *annual.md* ]]
if lookup after:2022-02-30 >/dev/null 2>&1; then exit 1; fi
[[ $(lookup text:reconcilemarker) == *annual.md* ]]
# Corrupt only the synthetic index posting lists, retaining the approved rows.
# Allow the deliberate shadow write in this one disposable SQLite process only.
sqlite3 -batch -bail -init /dev/null "$db" '.dbconfig defensive off' 'DELETE FROM catalog_idx;' >/dev/null
catalog repair
[[ $(lookup text:reconcilemarker) == *annual.md* ]]
chmod 000 annual.md
catalog refresh
[[ $(lookup text:reconcilemarker) == *'No current matches'* ]]
[[ $(dbq "SELECT count(*) FROM catalog WHERE body LIKE '%reconcilemarker%'") == 0 ]]
if LC_ALL=C grep -aq reconcilemarker "$db"; then print -u2 'Found stale full-text term'; exit 1; fi
catalog clear
[[ ! -e "$db" ]]
[[ $(lookup engine) == *'Set up local search'* ]]
print 'Search privacy, approval, recovery and ordering tests passed'
