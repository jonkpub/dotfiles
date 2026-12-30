#!/bin/zsh
# Source-code support must not expand an existing metadata or text grant.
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
mkdir -p "$HOME/Projects/demo/src"
cd "$HOME/Projects/demo/src"
print 'def compute_marker():' > functions.py
print 'compute_marker()' > caller.js
print 'export function build_project() {}' > module.ts
print 'func launchDemo() {}' > scene.swift
print 'func registerDemo() {}' > program.go
print 'class SampleItem {}' > sample.java
print 'const api_key = "fixture"' > invalid.js
print 'fn excluded_marker()' > data.bin
print 'fn original_marker()' > intro.blood
for approval in add add-text; do
  catalog "$approval" Projects/demo
  [[ $(lookup symbol:compute_marker) == *'No current matches'* ]]
  catalog remove Projects/demo
done
catalog add-code Projects/demo
[[ $(catalog status) == *'including source code'* ]]
[[ $(lookup symbol:compute_marker) == *functions.py*caller.js* ]]
[[ $(lookup symbol:build_project) == *module.ts* ]]
[[ $(lookup symbol:launchDemo) == *scene.swift* ]]
[[ $(lookup symbol:registerDemo) == *program.go* ]]
[[ $(lookup symbol:SampleItem) == *sample.java* ]]
[[ $(lookup text:fixture) == *'No current matches'* ]]
[[ $(lookup text:excluded_marker) == *'No current matches'* ]]
[[ $(lookup text:original_marker) == *intro.blood* ]]
cd ..
chmod 111 src
[[ $(lookup symbol:compute_marker) == *'No current matches'* ]]
catalog refresh
chmod 700 src
[[ $(lookup symbol:compute_marker) == *'No current matches'* ]]
catalog refresh
[[ $(lookup symbol:compute_marker) == *functions.py*caller.js* ]]
# Restore a narrower grant while the catalog still holds source text.
db="$HOME/.local/share/dev-stack/search.db"
dbq() { sqlite3 -batch -bail -init /dev/null "$db" "$1"; }
dbq 'UPDATE scopes SET content=1'
[[ $(lookup symbol:compute_marker) == *'No current matches'* ]]
[[ $(lookup text:original_marker) == *intro.blood* ]]
catalog refresh
[[ $(dbq "SELECT count(*) FROM catalog WHERE body LIKE '%compute_marker%'") == 0 ]]
dbq 'UPDATE scopes SET content=0'
catalog refresh
[[ $(dbq 'SELECT sum(length(body)) FROM catalog') == 0 ]]
[[ $(lookup index:intro) == *intro.blood* ]]
dbq 'UPDATE scopes SET content=NULL'
[[ $(lookup index:intro) == *'No current matches'* ]]
[[ $(lookup text:original_marker) == *'No current matches'* ]]
if "$WS" search-index "$root" watch-path Projects/demo 2>/dev/null; then exit 1; fi
catalog refresh
[[ $(dbq 'SELECT count(*) FROM catalog') == 0 ]]
print 'New source-code grant, declaration ranking and ancestor permission checks passed'
