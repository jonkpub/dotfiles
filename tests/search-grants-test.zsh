#!/bin/zsh
# Simulate a restored or narrowed database while a scan owns the job lock.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
root=${0:A:h:h}
export WS=${WS:-$root/.build/workstation}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/search.XXXXXXXX")
export HOME=${tmp:A}
trap 'rm -r -- "$tmp"' EXIT
cd "$HOME"
mkdir -p sim/{bin,.build} Projects/demo
export REAL_TAGS="$root/.build/search-tags"
export DB="$HOME/.local/share/dev-stack/search.db"
cat >sim/.build/search-tags <<'SH'
#!/bin/sh
set -eu
if test "$1" = --check-stream && test -f "$HOME/late"; then
  "$REAL_TAGS" "$@"
  sqlite3 -batch -bail -init /dev/null "$DB" 'DELETE FROM approved'
  exit 0
fi
if test "$1" = --check-stream && test -f "$HOME/narrow"; then
  sqlite3 -batch -bail -init /dev/null "$DB" 'UPDATE scopes SET content=0'
fi
exec "$REAL_TAGS" "$@"
SH
print '#!/bin/sh\nexit 1' >sim/bin/workspace-search
chmod +x sim/.build/search-tags sim/bin/workspace-search
index() { "$WS" search-index "$HOME/sim" "$1" Projects/demo; }
dbq() { sqlite3 -batch -bail -init /dev/null "$DB" "$1"; }
clean() {
  [[ $(dbq "SELECT count(*) FROM catalog WHERE body<>''") == 0 ]] || return 1
  if LC_ALL=C grep -aq revokedmarker "$DB"; then return 1; fi
}
print revokedmarker >Projects/demo/a.md
index add-text
print revokedmarker >Projects/demo/b.md
touch narrow
if index refresh 2>/dev/null; then exit 1; fi
[[ $(dbq 'SELECT content FROM scopes') == 0 ]]
clean
rm narrow
index refresh
[[ $(dbq 'SELECT count(*) FROM catalog') == 2 ]]
index remove
# Revoke after the final content read, during checker shutdown.
index add-text
touch late
print revokedmarker >>Projects/demo/b.md
if index refresh 2>/dev/null; then exit 1; fi
[[ $(dbq 'SELECT count(*) FROM approved') == 0 ]]
[[ $(dbq 'SELECT count(*) FROM catalog') == 0 ]]
clean
rm late
index remove
for i in {1..255}; do print revokedmarker >Projects/demo/$i.md; done
index add-text
dbq 'UPDATE scopes SET content=0'
[[ $(index refresh-watch) == 'Catalog deferred' ]]
clean
index refresh
[[ $(dbq 'SELECT count(*) FROM catalog') == 257 ]]
index remove
print revokedmarker >Projects/demo/a.md
index add-text
dbq 'DELETE FROM scopes'
index refresh
clean
[[ $(dbq 'SELECT count(*) FROM catalog') == 0 ]]
# Re-enrollment must not resurrect data or metadata from an orphaned row.
index add-text
index tags-on
dbq 'DELETE FROM scopes; DELETE FROM approved'
index add
clean
[[ $(dbq 'SELECT count(*) FROM catalog') == 257 ]]
[[ $(dbq 'SELECT count(*) FROM metadata_grants') == 0 ]]
# A text-layer-only grant must never reuse first-page OCR from scan mode.
# Fake both extraction stages; no system PDF or OCR services run.
index remove
mkdir Projects/docs
print '%PDF-1.4' >Projects/docs/page.pdf
touch sim/.build/search-extract
cat >sim/bin/workspace-search-extract <<'SH'
#!/bin/sh
cat >/dev/null
case "$1" in
  pdf) if test -f "$HOME/layer"; then echo textlayer; fi ;;
  scan) echo revokedmarker ;;
  *) exit 1 ;;
esac
SH
chmod +x sim/bin/workspace-search-extract
docs() { "$WS" search-index "$HOME/sim" "$1" Projects/docs; }
lookup() { "$WS" monitor "$HOME/sim" files no no "$1"; }
if [[ $OSTYPE == darwin* ]] || (( $+commands[pdftotext] && $+commands[pdftoppm] && $+commands[tesseract] )); then
  docs add-scans
  [[ $(lookup text:revokedmarker) == *page.pdf* ]]
  dbq 'UPDATE scopes SET content=2'
  [[ $(lookup text:revokedmarker) != *page.pdf* ]]
  [[ $(docs refresh-watch) == 'Catalog deferred' ]]
  clean
  # A manual refresh must retry text-layer extraction without a file edit.
  touch layer
  docs refresh
  [[ $(lookup text:textlayer) == *page.pdf* ]]
  "$WS" search-index "$HOME/sim" tag $'Projects/docs/page.pdf\treview'
  [[ $(lookup tag:review) == *page.pdf* ]]
  [[ $(docs refresh) == *'0 new or changed'* ]]
fi
print 'Mid-scan grant changes, deferral, orphan cleanup and PDF permissions passed'
