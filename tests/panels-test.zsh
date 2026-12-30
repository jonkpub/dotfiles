#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
root=${0:A:h:h}
ws=${WS:-$root/.build/workstation}
tmp=$(mktemp -d); tmp=${tmp:A}
trap 'rm -r -- "$tmp" </dev/null' EXIT
export HOME=$tmp PATH="$tmp:$root/.build/blood-bin:$PATH"
mkdir -p "$HOME/Projects/demo" "$HOME/Documents"
print 'hello desktop' > "$HOME/Projects/demo/hello world.txt"
print 'private' > "$HOME/Projects/demo/.env"
ln -s "$HOME/Documents" "$HOME/Projects/demo/redirect"
panel() { "$ws" monitor "$root" "$1" no no "${@:2}"; }
token() { print -rn -- "$1" | od -An -tx1 | tr -d ' \n'; }
for page in health health-rollback processes maintenance startup power workspaces dictation files; do
  panel "$page" | awk -F'\t' 'NR==1 && NF!=2 {exit 1} NR>1 && NF!=6 {exit 1} END{if(NR<2)exit 1}'
done
folder=$(panel "browse-0-$(token Projects/demo)")
[[ $folder == *'hello world.txt'* && $folder != *redirect* && $folder != *'.env'* ]]
panel "browse-0-$(token 'Projects/demo/hello world.txt')" | grep -F 'hello desktop' >/dev/null
file=$(token 'Projects/demo/hello world.txt')
panel "browse-0-$file" | grep -F "browse-r0-$file" >/dev/null
for n in {1..62}; do touch "$HOME/Projects/demo/item$n"; done
revealed=$(panel "browse-r0-$file")
[[ $revealed == Files$'\t'Projects/demo$'\n'"browse-0-$file"$'\t'* && $revealed == *$'\tSelected\t'* && $revealed == *"browse-r1-$file"* ]]
next=$(panel "browse-r1-$file")
[[ $next == *"browse-r0-$file"* && $next != *'hello world.txt'* ]]
if panel "browse-r0-$(token Projects/demo)" >/dev/null 2>&1; then exit 1; fi
if [[ $OSTYPE == darwin* ]]; then
  panel power | grep -F 'display-15' >/dev/null
  trap '"$root/bin/workspace-host" stop; sleep 1.2; rm -r -- "$tmp" </dev/null' EXIT
  "$ws" control "$root" display-15 >/dev/null
  [[ $("$root/bin/workspace-host" remaining) -gt 0 ]]
  "$ws" control "$root" stop >/dev/null
  [[ $("$root/bin/workspace-host" remaining) == 0 ]]
else
  if DBUS_SESSION_BUS_ADDRESS="" panel power | grep -F 'display-' >/dev/null; then exit 1; fi
fi
for bad in 'Projects/demo/redirect' 'Projects/../Documents' 'Projects/demo/.env' 'Library'; do
  if panel "browse-0-$(token "$bad")" >/dev/null 2>&1; then exit 1; fi
done
for bad in stop-all display-0 display-999 awake-0 awake-999 desk-11 focus-random dictate-bogus open-ff; do
  if "$ws" control "$root" "$bad" >/dev/null 2>&1; then exit 1; fi
done
if command -v bfd >/dev/null || command -v fd >/dev/null || command -v fdfind >/dev/null; then
  [[ $(panel files 'hello world.txt') == *'Set up local search'* ]]
  if [[ $OSTYPE == darwin* ]]; then
    [[ $(panel files 'walk:hello world.txt') == *'child policy unverified'* ]]
  else
    panel files 'walk:hello world.txt' | grep -F 'Projects/demo/hello world.txt' >/dev/null
  fi
fi
if [[ $OSTYPE == linux* ]]; then
  cat >"$tmp/hyprctl" <<'MOCK'
#!/bin/sh
case "$*" in
  '-j activeworkspace') echo '{"id":4}' ;;
  'dispatch workspace 2'|'dispatch movefocus l') echo ok ;;
  *) exit 1 ;;
esac
MOCK
  chmod +x "$tmp/hyprctl"
  panel workspaces | grep 'Workspace 4.*Active' >/dev/null
  "$ws" control "$root" desk-2
  "$ws" control "$root" focus-left
  cat >"$tmp/hyprctl" <<'LUA'
#!/bin/sh
case "$*" in
  '-j activeworkspace') echo '{"id":4}' ;;
  'dispatch hl.dsp.focus({ workspace = "2" })'|'dispatch hl.dsp.focus({ direction = "l" })') echo ok ;;
  *) exit 7 ;;
esac
LUA
  "$ws" control "$root" desk-2
  "$ws" control "$root" focus-left
  for bad in desk-02 desk-0 focus-leftx; do
    if "$ws" control "$root" "$bad" >/dev/null 2>&1; then exit 1; fi
  done
fi
print 'Workstation panels passed'
