#!/bin/zsh
# Snapshot-scoped labels. Never read actual Finder tags or unapproved files.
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
mkdir -p "$HOME/Projects/demo" "$HOME/Downloads"
cd "$HOME"
file="Projects/demo/Report's copy.md"
print nonindexed > "$file"
print confidential > Downloads/other.md
print ignore > Projects/demo/.env
ln -s "$HOME/Downloads/other.md" Projects/demo/link.md
catalog add Projects/demo
for bad in Downloads/other.md Projects/demo/.env Projects/demo/link.md ../outside; do
  if catalog tag "$bad" invalid 2>/dev/null; then exit 1; fi
done
for bad in '' '../tag' 'private key' 'too:complex' $'ok\tsecond'; do
  if catalog tag "$file" "$bad" 2>/dev/null; then exit 1; fi
done
catalog tag "$file" Work
catalog tag "$file" work
catalog tag "$file" urgent
[[ $(dbq 'SELECT count(*) FROM search_tags') == 2 ]]
[[ $(lookup tag:WORK) == *"Report's copy.md"* ]]
[[ $(lookup tag:wor) == *'No current matches'* ]]
[[ $(dbq 'SELECT sum(length(body)) FROM catalog') == 0 ]]
catalog save priority tag:urgent
[[ $(lookup saved:priority) == *"Report's copy.md"* ]]
catalog untag "$file" urgent
[[ $(lookup saved:priority) == *'No current matches'* ]]
print changed > "$file"
[[ $(lookup tag:work) == *'No current matches'* ]]
if catalog tag "$file" new 2>/dev/null; then exit 1; fi
catalog refresh
[[ $(dbq 'SELECT count(*) FROM search_tags') == 0 ]]
catalog tag "$file" new
chmod 111 Projects/demo
[[ $(lookup tag:new) == *'No current matches'* ]]
catalog refresh
chmod 700 Projects/demo
[[ $(dbq 'SELECT count(*) FROM search_tags') == 0 ]]
catalog refresh
catalog tag "$file" new
catalog remove Projects/demo
[[ $(dbq 'SELECT count(*) FROM search_tags') == 0 ]]
print 'Manual tags, revocation, removal, idempotence and snapshot checks passed'
