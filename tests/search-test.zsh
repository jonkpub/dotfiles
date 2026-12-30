#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
root=${0:A:h:h}
export WS=${WS:-$root/.build/workstation}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/search.XXXXXXXX")
export HOME=${tmp:A}
trap 'rm -r -- "$tmp" </dev/null' EXIT
catalog() { "$root/bin/workspace-search" "$@"; }
lookup() { "$WS" monitor "$root" files no no "$1"; }
mkdir -p "$HOME/Projects/demo" "$HOME/Projects/misc" "$HOME/Desktop"
cd "$HOME/Projects/demo"
print 'unusual phrase' > "test's note.md"
print 'omitme' > secret.txt
print 'omitme' > .env
ln -s "$HOME/Projects/misc" redirect
print 'metadata only' > ../misc/story.txt
print 'image' > "$HOME/Desktop/Screenshot 2026.png"
[[ $(catalog) == 'No locations'* ]]
[[ $(lookup 'text:unusual') == *'Set up local search'* ]]
catalog add-text Projects/demo
catalog add Projects/misc
catalog add Desktop
[[ $(catalog) == '3 locations, 3 files, 1 text locations' ]]
[[ $(lookup 'text:unusual phrase') == *"test's note.md"* ]]
[[ $(lookup 'text:metadata') == *'No current matches'* ]]
[[ $(lookup 'index:STORY') == *story.txt* ]]
[[ $(lookup 'kind:md') == *"test's note.md"* ]]
[[ $(lookup 'shots:') == *Screenshot* ]]
[[ $(lookup 'text:omitme') == *'No current matches'* ]]
[[ $(catalog refresh) == *'0 new or changed'* ]]
if catalog add Projects 2>/dev/null; then exit 1; fi
if catalog add Projects/demo/redirect 2>/dev/null; then exit 1; fi
print 'different' > "test's note.md"
[[ $(lookup 'text:unusual') == *'No current matches'* ]]
[[ $(catalog refresh) == *'1 new or changed'* ]]
[[ $(lookup 'text:different') == *"test's note.md"* ]]
mv "test's note.md" next.md
catalog refresh
[[ $(lookup 'text:different') == *next.md* ]]
chmod 000 next.md
[[ $(lookup 'text:different') == *'No current matches'* ]]
catalog refresh
chmod 600 next.md
mv ../misc ../elsewhere
ln -s ../elsewhere ../misc
[[ $(lookup 'index:story') == *'No current matches'* ]]
catalog refresh
[[ $(catalog) == '3 locations, 2 files, 1 text locations' ]]
catalog remove Projects/misc
[[ $(lookup 'index:story') == *'No current matches'* ]]
catalog clear
[[ $(catalog) == 'No locations'* ]]
print 'Search tests passed'
