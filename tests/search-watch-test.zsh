#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
root=${0:A:h:h}
export WS=${WS:-$root/.build/workstation}
tmp=$(mktemp -d)
export HOME=${tmp:A}
pid=''
cleanup() {
  if [[ -n $pid ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi
  rm -r -- "$tmp"
}
trap cleanup EXIT
mkdir -p "$HOME/Projects/demo"
cd "$HOME/Projects/demo"
"$root/bin/workspace-search" add-text Projects/demo
"$root/bin/workspace-search" watch Projects/demo >"$HOME/log" &
pid=$!
expect_refresh() {
  local i
  for i in {1..100}; do
    kill -0 "$pid" || return 1
    if [[ -f "$HOME/log" ]] && [[ $(wc -l <"$HOME/log") -ge $1 ]] && [[ $("$WS" monitor "$root" files no no "$2") == *"$3"* ]]; then return 0; fi
    sleep 0.1
  done
  print -u2 "Missed change $1"
  return 1
}
expect_refresh 1 text:fixture 'No current matches'
mkdir sub
print fixture >sub/entry.md
expect_refresh 2 text:fixture entry.md
print revised >sub/entry.md
expect_refresh 3 text:revised entry.md
mv sub/entry.md sub/moved.md
expect_refresh 4 text:revised moved.md
rm sub/moved.md
expect_refresh 5 text:revised 'No current matches'
[[ $("$root/bin/workspace-search" status) == *'0 files'* ]]
print 'Search watcher tests passed'
