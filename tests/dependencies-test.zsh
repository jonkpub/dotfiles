#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
cd "${0:A:h:h}"
mkdir -p .build
tmp=$(mktemp -d "$PWD/.build/dependencies.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
ws=${WS:-$PWD/.build/workstation}
ws=${ws:A}
export HOME=$tmp/home
mkdir "$HOME" "$tmp/bin" "$tmp/.build"
cd "$tmp"
cat > bin/stub <<'SH'
#!/bin/sh
echo "${0##*/} $*" >> "$HOME/calls"
echo "$HOME/private" >&2
case "$MODE" in
  error) echo 'b true'; exit 1 ;;
  malformed) echo "$HOME/private"; exit 0 ;;
esac
case "${0##*/} $*" in
  'mdutil -s /') printf '/:\n\tIndexing %s.\n' "$MODE" ;;
  'launchctl managername') echo Aqua ;;
  'busctl --user --auto-start=no --timeout=750ms get-property org.freedesktop.portal.Desktop /org/freedesktop/portal/desktop org.freedesktop.portal.GlobalShortcuts version')
    if [ "$MODE" = unsupported ]; then echo 'u 0'; else echo 'u 1'; fi ;;
  busctl\ --*\ --auto-start=no\ --timeout=750ms\ call\ org.freedesktop.DBus\ /org/freedesktop/DBus\ org.freedesktop.DBus\ NameHasOwner\ s\ *)
    if [ "$MODE" = absent ]; then echo 'b false'; else echo 'b true'; fi ;;
  *) echo unexpected >> "$HOME/calls"; exit 1 ;;
esac
SH
chmod +x bin/stub
report() {
  : > "$HOME/calls"
  result=$(/usr/bin/env -i HOME="$HOME" PATH="$tmp/bin" MODE="$2" \
    DBUS_SESSION_BUS_ADDRESS="${3-unix:path=/mock}" "$ws" dependencies "$tmp" 2>&1)
  calls=$(<"$HOME/calls")
  [[ $result == "Desktop dependencies · $1"* && $result != *private* && $result != *"$tmp"* && $calls != *unexpected* ]]
}
os=linux
if [[ $OSTYPE == darwin* ]]; then os=darwin
elif [[ -d /usr/share/omarchy ]]; then os=omarchy; fi
report "$os" enabled
if [[ $os == darwin ]]; then
  [[ $result == *'assertion helper not found'*'launch context unknown'*'root indexing unknown'* && -z $calls ]]
else
  [[ $result == *'systemd-inhibit not found'*'FileManager1 unknown'* && -z $calls ]]
fi
for tool in mdutil launchctl open caffeinate busctl systemd-inhibit xdg-open hyprctl walker; do
  ln -s stub bin/$tool
done
for helper in assertion display reveal appsearch; do ln -s ../bin/stub .build/workspace-$helper; done
report "$os" enabled
if [[ $os == darwin ]]; then
  [[ $result == *'assertion helper present'*'open present'*'launch context Aqua'*'root indexing enabled'* ]]
  [[ $calls == $'launchctl managername\nmdutil -s /' ]]
  report darwin disabled
  [[ $result == *'root indexing disabled'* ]]
  for mode in error malformed; do
    report darwin "$mode"
    [[ $result == *'launch context unknown'*'root indexing unknown'* ]]
  done
else
  [[ $result == *'login1 owned'*'ScreenSaver owned'*'FileManager1 owned'*'Reveal helper present'*'GlobalShortcuts advertised'* ]]
  [[ $calls == *'NameHasOwner s org.freedesktop.FileManager1'* && ${#${(f)calls}} == 5 ]]
  report "$os" unsupported
  [[ $result == *'desktop portal owned · GlobalShortcuts unknown'* ]]
  for mode in error malformed; do
    report "$os" "$mode"
    [[ $result == *'login1 unknown'*'FileManager1 unknown'*'desktop portal unknown'* && $calls != *get-property* ]]
  done
  for address in '' autolaunch: 'unix:path=/mock;autolaunch:'; do
    report "$os" enabled "$address"
    [[ $result == *'login1 owned'*'FileManager1 unknown'* && $calls != *--user* ]]
  done
  ln -s stub bin/omarchy
  report omarchy absent
  [[ $result == *'FileManager1 unowned'*'desktop portal unowned'*'GlobalShortcuts unknown'*'hyprctl present · Walker present'* && $calls != *get-property* ]]
fi
/usr/bin/env -i HOME="$HOME" PATH="$tmp/bin" MODE=enabled DBUS_SESSION_BUS_ADDRESS=unix:path=/mock \
  "$ws" monitor "$tmp" health-dependencies no no |
  awk -F '\t' 'NR==1 && NF!=2 {exit 1} NR>1 && NF!=6 {exit 1} END {if(NR<5)exit 1}'
print 'Synthetic desktop dependencies passed'
