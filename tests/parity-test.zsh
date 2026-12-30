#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
trap 'print -u2 "parity-test.zsh:$LINENO failed"' ZERR
root=${0:A:h:h}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/search.XXXXXXXX")
export HOME=${tmp:A}
trap 'rm -r -- "$tmp" </dev/null' EXIT
cd "$root"
mkdir -p "$HOME/Projects/demo"
print image >"$HOME/Projects/demo/Screenshot example.png"
for feature in power search files; do
  [[ $(bin/workspace feature "$feature") == "$feature on" ]]
  [[ $(bin/workspace feature "$feature" off) == "$feature off" ]]
done
[[ $(bin/workspace power --text) == Disabled* ]]
[[ $(bin/workspace files --text) == Disabled* ]]
[[ $(bin/workspace screenshots --text) == Disabled* ]]
if bin/workspace search add Projects/demo >/dev/null 2>&1; then exit 1; fi
for op in awake-15 filemkdir-50726f6a65637473-6e6577; do
  if .build/workstation control "$root" "$op" >/dev/null 2>&1; then exit 1; fi
done
bin/workspace feature search on >/dev/null
# Diagnose the two platform prerequisites before the first catalog write.
# Never trace the contents of a panel or a permission token on failure.
sqlite3 -batch -bail -init /dev/null :memory: 'CREATE VIRTUAL TABLE probe USING fts5(body);' ||
  { print -u2 'Search needs a SQLite CLI with FTS5.'; exit 1; }
[[ $(print -r -- "$HOME/Projects/demo" | .build/search-tags --check) == 1 ]] ||
  { print -u2 'Search fixture needs readable, local directory ancestors.'; exit 1; }
bin/workspace search add Projects/demo >/dev/null
[[ $(bin/workspace screenshots example --text) == *'Screenshot example.png'* ]]
[[ $(bin/workspace files --text 'shots:example') == *'Screenshot example.png'* ]]
[[ $(bin/workspace files --text) == Disabled* ]]
bin/workspace feature files on >/dev/null
bin/workspace feature power on >/dev/null
[[ $(bin/workspace power --text 45) == *awake-45* ]]
[[ $(bin/workspace files --text) == Files* ]]
if bin/workspace feature ../x off >/dev/null 2>&1; then exit 1; fi
bin/workspace search remove Projects/demo >/dev/null
token=50726f6a656374732f64656d6f
settings() { .build/workstation monitor "$root" "browse-index-$token" no no; }
[[ $(settings) == *"names-$token"* ]]
[[ $(settings) == *"codebase-$token"* && $(settings) == *"scans-$token"* ]]
permit=$(settings | awk -F '\t' '$1 ~ /^names-/{print $1}')
[[ $permit == names-${token}09* ]]
mv "$HOME/Projects/demo" "$HOME/Projects/original"
mkdir "$HOME/Projects/demo"
if .build/workstation control "$root" "$permit" 2>/dev/null; then exit 1; fi
if .build/workstation control "$root" "plaintext-$token" 2>/dev/null; then exit 1; fi
if .build/workstation search-index "$root" add-text Projects/demo 1:2 2>/dev/null; then exit 1; fi
rmdir "$HOME/Projects/demo"
mv "$HOME/Projects/original" "$HOME/Projects/demo"
.build/workstation control "$root" "$permit"
for i in {1..50}; do
  if [[ $(settings) == *"unindex-$token"* ]]; then break; fi
  sleep 0.1
done
[[ $(settings) == *"unindex-$token"* ]]
[[ $(bin/workspace screenshots --text) == *'Screenshot example.png'* ]]
[[ $(settings) != *"codebase-$token"* && $(settings) != *"scans-$token"* ]]
print 'Independent desktop switches and screenshot search passed'
