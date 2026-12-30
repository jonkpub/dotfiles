#!/bin/zsh
# Synthetic home. A foreground watch reconciles bursts, restart gaps and root loss.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
root=${0:A:h:h}
export WS=${WS:-$root/.build/workstation}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/search.XXXXXXXX")
export HOME=${tmp:A}
pid=''
cleanup() {
  if [[ -n $pid ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi
  chmod 700 "$HOME/Projects/demo" 2>/dev/null || true
  rm -r -- "$tmp"
}
trap cleanup EXIT
folder="$HOME/Projects/demo"
mkdir -p "$folder" "$HOME/offline" "$HOME/budget/bin"
db="$HOME/.local/share/dev-stack/search.db"
catalog() { "$root/bin/workspace-search" "$@"; }
rows() { sqlite3 -cmd '.timeout 3000' -batch -bail -init /dev/null "$db" "select count(*) from catalog"; }
expect_count() {
  local i
  for i in {1..100}; do
    if [[ $(rows) == "$1" ]]; then return 0; fi
    sleep .1
  done
  return 1
}
start_watch() {
  "$root/bin/workspace-search" watch Projects/demo >>"$HOME/log" &
  pid=$!
}
cd "$HOME"
for i in {1..50}; do print value > "$HOME/offline/$i.md"; done
catalog add-text Projects/demo
start_watch
for i in {1..100}; do [[ -s "$HOME/log" ]] && break; sleep .05; done
[[ -s "$HOME/log" ]]
mv "$HOME/offline" "$folder/new"
expect_count 50
for i in {1..50}; do mv "$folder/new/$i.md" "$folder/$i.md"; done
print value > "$folder/done.md"
expect_count 51
kill "$pid"; wait "$pid" || true; pid=''
# A change with no listener must be found by startup reconciliation.
rm "$folder/done.md"
start_watch
expect_count 50
mv "$folder" "$HOME/detached"
mkdir "$folder"
print omitted > "$folder/not-approved.md"
expect_count 0
if catalog watch Projects/demo >/dev/null 2>&1; then exit 1; fi
catalog remove Projects/demo
# Force resource pressure in the synthetic checkout only.
print '#!/bin/sh\nexit 1' > "$HOME/budget/bin/workspace-search"
chmod +x "$HOME/budget/bin/workspace-search"
mkdir "$HOME/budget/.build"
cp "$root/.build/search-tags" "$HOME/budget/.build/"
for i in {1..256}; do print fixture > "$folder/$i.md"; done
catalog add Projects/demo
print value > "$folder/new.md"
[[ $("$WS" search-index "$HOME/budget" refresh-watch Projects/demo) == "Catalog deferred" ]]
[[ $(rows) == 257 ]]
catalog refresh Projects/demo
[[ $(rows) == 258 ]]
# The owner has read but lacks search permission. Other execute bits
# must not allow a watcher or defer the purge under resource pressure.
chmod 411 "$folder"
if "$WS" search-index "$HOME/budget" watch-path Projects/demo 2>/dev/null; then exit 1; fi
"$WS" search-index "$HOME/budget" refresh-watch Projects/demo
chmod 700 "$folder"
[[ $(rows) == 0 ]]
print 'Watcher burst, restart, detached-root and resource tests passed'
