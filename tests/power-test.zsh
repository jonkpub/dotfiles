#!/bin/zsh
# Only exercise requests in a disposable service directory.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
root=${0:A:h:h}
ws=${WS:-$root/.build/workstation}
sensor=${ws:h}/workspace-assertion
tmp=$(mktemp -d)
tmp=${tmp:A}
export HOME=$tmp PATH="$tmp:$PATH"
host=$root/bin/workspace-host
trap '"$host" stop || true; sleep 0.2; rm -r -- "$tmp"' EXIT
if [[ $OSTYPE == darwin* ]]; then
  mkdir "$tmp/providers"
  cp "$ws" "$tmp/providers/workstation"
  ws=$tmp/providers/workstation
  cat > "$tmp/providers/workspace-assertion" <<'MOCK'
#!/bin/sh
case "$1" in
  awake|display) echo held; exec /bin/cat ;;
  cpu) echo '100 50' ;;
  interface) test "$2" = lo0 ;;
  idle) echo 61 ;;
  *) exit 1 ;;
esac
MOCK
  chmod +x "$tmp/providers/workspace-assertion"
fi
if [[ $OSTYPE == linux* ]]; then
  cat > "$tmp/systemd-inhibit" <<'MOCK'
#!/bin/sh
[ "$1" = "--what=idle:sleep" ] || exit 2
echo acquired >> "$HOME/inhibitors"
shift 4
"$@"
echo released >> "$HOME/inhibitors"
MOCK
  chmod +x "$tmp/systemd-inhibit"
fi
power_run() { "$ws" control "$root" "$1" >/dev/null; }
power_panel() { "$ws" monitor "$root" power no no "$@"; }
power_first() { power_panel | awk -F'\t' '$1~/^end-/ && !seen++ {print substr($1,5)}'; }
mkdir "$HOME/Downloads"
[[ $(power_panel 'daily 23:15-07:00') == *'awake-daily23150700'* ]]
[[ $(power_panel 'battery 55') == *'awake-battery55'* ]]
[[ $(power_panel 'app Code') == *'awake-app436f6465'* ]]
[[ $(power_panel 'focus Code') == *'awake-focus436f6465'* ]]
[[ $(power_panel 'idle 5 + interface en0') == *'awake-allzidle5zinterface656e30'* ]]
[[ $(power_panel 'until 10:01') == *'awake-until1001'* ]]
[[ $(power_panel 'ac + cpu 60 + external') == *'awake-allzaczcpu60zexternal'* ]]
[[ $(power_panel 'usb Keyboard') == *'awake-usb4b6579626f617264'* ]]
[[ $(power_panel 'volume SSD') == *'awake-volume535344'* ]]
for invalid in awake-allzacz20 awake-cpu101 awake-usb2f awake-daily24001100 awake-battery101 awake-until1234foo awake-app00 awake-00 awake-721 awake-focus2f awake-idle0 awake-interface2f; do
  if power_run "$invalid" 2>/dev/null; then exit 1; fi
done
power_run awake-45
id=$(power_first)
[[ $id == <-> ]]
power_run "extend-$id"
[[ $(power_panel) == *'60 min left'* ]]
if [[ $OSTYPE == darwin* ]]; then
  power_run display-forever
else
  power_run awake-forever
fi
power_run "end-$id"
[[ $("$host" remaining) -gt 0 ]]
power_run awake-downloads
[[ $(power_panel) == *Waiting* ]]
touch "$HOME/Downloads/demo.part"
power_run awake-ac
power_run awake-allzdownloadszvolume0001 2>/dev/null && exit 1
power_run awake-allzdownloadszvolume444f5446494c45535f554e4d4f554e544544
[[ $(power_panel) == *'While downloading + Mounted · DOTFILES_UNMOUNTED'*Waiting* ]]
power_run awake-cpu100
[[ $(power_panel) == *'CPU at least 100%'*Waiting* ]]
[[ $(power_panel) == *'While downloading'*Active* ]]
trigger=$(power_panel | awk -F'\t' '$1~/^pause-/ && !seen++ {print $1}')
[[ $trigger == pause-<-> ]]
power_run "$trigger"
[[ $(power_panel) == *'Resume trigger'* ]]
power_run stop
[[ $("$host" remaining) == 0 && $("$host" list) == '[]' ]]
if [[ $OSTYPE == linux* ]]; then
  [[ $(<"$tmp/inhibitors") == $'acquired\nreleased' ]]
fi

# Check compositor backends with deterministic responses, never sending a key
# or changing a real desktop. XWayland idle time would miss native clients.
cat > "$tmp/xprintidle" <<'MOCK'
#!/bin/sh
echo 125500
MOCK
cat > "$tmp/gdbus" <<'MOCK'
#!/bin/sh
echo '(uint64 120000,)'
MOCK
cat > "$tmp/hyprctl" <<'MOCK'
#!/bin/sh
echo '{"class":"Code"}'
MOCK
cat > "$tmp/xprop" <<'MOCK'
#!/bin/sh
if [ "$1" = -root ]; then echo '_NET_ACTIVE_WINDOW(WINDOW): window id # 0x3ab'
else echo 'WM_CLASS(STRING) = "code", "Code"'; fi
MOCK
chmod +x "$tmp/"{xprintidle,gdbus,hyprctl,xprop}
HYPRLAND_INSTANCE_SIGNATURE='' SWAYSOCK='' NIRI_SOCKET='' WAYLAND_DISPLAY='' DISPLAY=:99 "$host" focus Code
[[ $(WAYLAND_DISPLAY='' DISPLAY=:99 "$host" idle) == 125 ]]
[[ $(WAYLAND_DISPLAY=wayland-9 DISPLAY=:99 "$host" idle) == 120 ]]
if (( $+commands[jq] )); then
  HYPRLAND_INSTANCE_SIGNATURE=mock "$host" focus Code
  if HYPRLAND_INSTANCE_SIGNATURE=mock "$host" focus Other; then exit 1; fi
fi
if [[ $OSTYPE == darwin* && -x $sensor ]]; then
  "$sensor" interface lo0
  [[ $("$sensor" idle) == <-> ]]
  if "$sensor" focus 'Nonexistent Test Application 1F6A'; then exit 1; fi
fi

# Keep crash tests isolated from real IOKit and logind assertions. Start a
# dedicated process, record its own pid and parent, and only signal that pair.
mkdir "$tmp/fixture"
cp "$ws" "$tmp/fixture/workstation"
ws=$tmp/fixture/workstation
cat > "$tmp/fixture/workspace-assertion" <<'MOCK'
#!/bin/sh
echo "$$ $PPID" > "$HOME/pids"
echo held
exec /bin/cat
MOCK
chmod +x "$tmp/fixture/workspace-assertion"
ln -sf "$tmp/fixture/workspace-assertion" "$tmp/systemd-inhibit"
power_run awake-forever
read -r helper owner < "$tmp/pids"
[[ $helper == <-> && $owner == <-> && $(ps -p "$helper" -o ppid= | tr -d ' ') == $owner ]]
kill -KILL "$helper"
for _ in {1..80}; do
  [[ $("$host" list) == '[]' ]] && break
  sleep 0.1
done
[[ $("$host" list) == '[]' && $("$host" remaining) == 0 ]]
power_run awake-forever
read -r helper owner < "$tmp/pids"
[[ $helper == <-> && $owner == <-> && $(ps -p "$helper" -o ppid= | tr -d ' ') == $owner ]]
[[ $(ps -p "$owner" -o command=) == *"$host owner $ws"* ]]
kill -KILL "$owner"
for _ in {1..40}; do
  kill -0 "$helper" 2>/dev/null || break
  sleep 0.1
done
if kill -0 "$helper" 2>/dev/null; then exit 1; fi
[[ $("$host" list) == '[]' ]]
power_run awake-15
[[ $(power_panel) == *'15 min left'* ]]
[[ $(power_panel | grep -c '^end-') == 1 ]]
power_run stop
print 'Power sessions passed'
