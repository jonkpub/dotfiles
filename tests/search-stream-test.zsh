#!/bin/zsh
# A real directory preflight followed by a late denial or a broken pipe.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
root=${0:A:h:h}
export WS=${WS:-$root/.build/workstation}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/search.XXXXXXXX")
export HOME=${tmp:A}
trap 'chmod 700 "$HOME/Projects/demo/group" 2>/dev/null || true; rm -r -- "$tmp"' EXIT
cd "$HOME"
mkdir -p sim/.build Projects/demo/group
export REAL_TAGS="$root/.build/search-tags"
cat > sim/.build/search-tags <<'SH'
#!/bin/sh
set -eu
if [ "$MODE" = malformed ] && [ "$1" = --check ]; then
  while IFS= read -r file; do echo unknown; done
  exit 0
fi
if [ "$1" != --check-stream ]; then exec "$REAL_TAGS" "$@"; fi
echo $$ >> "$HOME/pids"
case "$MODE" in
  revoke) chmod 111 "$HOME/Projects/demo/group"; exec "$REAL_TAGS" "$@" ;;
  replace)
    mv "$HOME/Projects/demo" "$HOME/original"
    mkdir "$HOME/Projects/demo"
    mv "$HOME/original/group" "$HOME/Projects/demo/"
    exec "$REAL_TAGS" "$@" ;;
  normal) exec "$REAL_TAGS" "$@" ;;
  stale) while IFS= read -r file; do echo '0:1'; done ;;
  short) read -r file; printf '0:' ;;
  badexit) "$REAL_TAGS" "$@"; exit 1 ;;
esac
SH
chmod +x sim/.build/search-tags
for name in one two three; do print marker > "Projects/demo/group/$name.md"; done
index() { MODE=$1 "$WS" search-index "$HOME/sim" "$2" Projects/demo; }
rows() { sqlite3 -batch -bail -init /dev/null "$HOME/.local/share/dev-stack/search.db" 'SELECT count(*) FROM catalog'; }
for mode in stale short badexit; do
  if index "$mode" add-text 2>/dev/null; then exit 1; fi
  [[ $(rows) == 0 ]]
done
index revoke add-text
[[ $(rows) == 0 ]]
chmod 700 Projects/demo/group
index normal refresh
[[ $(rows) == 3 ]]
index normal refresh
# One child per scan with changed content; none on the idle refresh.
[[ $(wc -l <pids) -eq 5 ]]
while read -r child; do
  if kill -0 "$child" 2>/dev/null; then exit 1; fi
done <pids
# Moving an intact subtree keeps its file signatures, but loses approval.
print changed >> Projects/demo/group/one.md
index replace refresh
[[ $(rows) == 0 ]]
mv Projects/demo/group original/
rmdir Projects/demo
mv original Projects/demo
index normal refresh
[[ $(rows) == 3 ]]
# A broken checker is an error, not evidence that every file vanished.
if index malformed refresh 2>/dev/null; then exit 1; fi
[[ $(rows) == 3 ]]
mv sim/.build/search-tags sim/helper
for action in refresh watch-path; do
  if index normal "$action" 2>/dev/null; then exit 1; fi
done
result=$("$WS" monitor "$HOME/sim" files no no text:marker 2>/dev/null || true)
[[ $result != *one.md* && $result != *two.md* && $result != *three.md* ]]
[[ $(rows) == 3 ]]
print 'Search stream framing, revocation and cleanup passed'
