#!/bin/zsh
# All OS commands, power supplies and session state are fixtures.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
repo=${0:A:h:h}
ws=${WS:-$repo/.build/workstation}
tmp=$(mktemp -d)
trap 'rm -r -- "$tmp"' EXIT
export HOME=${tmp:A} PATH="${tmp:A}/bin:/usr/bin:/bin"
mkdir -p "$HOME/bin" "$HOME/supply"
sed -e 's@/usr/bin/pmset@fixture-pmset@g' \
    -e 's@/sys/class/power_supply@$HOME/supply@g' \
    -e 's@\$OSTYPE@$FIXTURE_OS@g' "$repo/bin/workspace-host" > "$HOME/bin/sensor"
cat > "$HOME/bin/fixture-pmset" <<'SH'
#!/bin/sh
[ "$*" = "-g batt" ] || exit 1
cat "$HOME/pm"
SH
cat > "$HOME/bin/upower" <<'SH'
#!/bin/sh
[ "$*" = "-i /org/freedesktop/UPower/devices/DisplayDevice" ] || exit 1
cat "$HOME/up"
SH
cat > "$HOME/bin/workspace-host" <<'SH'
#!/bin/sh
case "$1" in
  list) cat "$HOME/items";;
  power-stats|power-trial|power-history) exit 0;;
  power-supply) echo sample >> "$HOME/count"; exec sensor power-supply;;
  *) echo unexpected >> "$HOME/count"; exit 1;;
esac
SH
chmod +x "$HOME/bin/"*
panel() { "$ws" monitor "$HOME" power no no "$@"; }
sample() { sensor power-supply; }
export FIXTURE_OS=darwin
print '[]' > "$HOME/items"
panel >/dev/null
print '[{"id":1,"mode":"compare","reason":"week","scope":"display","started":1,"deadline":2},
        {"id":2,"paused":true,"reason":"forever","scope":"awake","started":1,"deadline":0},
        {"id":3,"active":false,"reason":"ac","scope":"awake","started":1,"deadline":0}]' > "$HOME/items"
[[ $(panel) == *"Seven-day comparison"*"Paused"*"Waiting"* ]]
print '[{"id":4,"reason":"forever","scope":"display","started":1,"deadline":0},
        {"id":5,"reason":"15","scope":"awake","started":1,"deadline":2}]' > "$HOME/items"
panel history >/dev/null
panel 15 >/dev/null
[[ ! -e $HOME/count ]]
cat > "$HOME/pm" <<'PM'
Now drawing from 'Battery Power'
 -InternalBattery-0 (id=PRIVATE) 18%; discharging; 1:07 remaining present: true
PM
[[ $(sample) == 'battery 18 67' ]]
result=$(panel)
[[ $result == *'On battery · 18% charged · ~67 min'*'Save work and plug in soon'*'end the display request'* && $result != *PRIVATE* ]]
[[ $(<$HOME/count) == sample ]]
cat > "$HOME/pm" <<'PM'
Now drawing from 'AC Power'
 -InternalBattery-0 (id=PRIVATE) 83%; charging; 0:32 remaining present: true
PM
[[ $(sample) == 'ac 83 -' ]]
[[ $(panel) == *'External power · 83% charged'* ]]
print "Now drawing from 'AC Power'" > "$HOME/pm"
[[ $(sample) == 'ac - -' ]]
print ' -InternalBattery-0 (id=PRIVATE) 101%; discharging; 0:99 remaining' > "$HOME/pm"
[[ $(sample) == 'unknown - -' ]]
[[ $(panel) == *'Power supply unavailable'*'Check the power connection'* ]]

export FIXTURE_OS=linux
pack=$HOME/supply/PRIVATE
line=$HOME/supply/line
mkdir "$pack" "$line"
print Battery > "$pack/type"
print Mains > "$line/type"
print 0 > "$line/online"
print Discharging > "$pack/status"
print 0 > "$pack/capacity"
print 420 > "$pack/time_to_empty_now"
[[ $(sample) == 'battery 0 7' ]]
print 1 > "$line/online"
[[ $(sample) == 'ac 0 -' ]]
print 0 > "$line/online"
print Unknown > "$pack/status"
print -r -- '-10' > "$pack/capacity"
print PRIVATE > "$pack/time_to_empty_now"
[[ $(sample) == 'unknown - -' ]]
cat > "$HOME/up" <<'UP'
  serial: PRIVATE
  present: yes
  state: discharging
  percentage: 32.9%
  time to empty: 1.5 hours
UP
[[ $(sample) == 'battery 32 90' ]]
print '[{"id":6,"mode":"drive","reason":"15","scope":"awake","started":1,"deadline":2}]' > "$HOME/items"
[[ $(panel) == *'On battery · 32% charged'*'End the disk request'* ]]
print '[{"id":7,"reason":"forever","scope":"awake","started":1,"deadline":0}]' > "$HOME/items"
[[ $(panel) == *'end the open-ended request'* ]]
print 'present: no\nstate: charging\npercentage: 92%' > "$HOME/up"
[[ $(sample) == 'unknown - -' ]]
print 'present: yes\nstate: charging\npercentage: 100%' > "$HOME/up"
[[ $(sample) == 'ac 100 -' ]]
print 'present: yes\nstate: unknown\npercentage: 120%' > "$HOME/up"
[[ $(sample) == 'unknown - -' ]]
print 12 > "$pack/capacity"
print Discharging > "$pack/status"
print 'present: yes\nstate: discharging\npercentage: 65%' > "$HOME/up"
[[ $(sample) == 'battery 12 -' ]]
mkdir "$HOME/supply/other"
print Battery > "$HOME/supply/other/type"
print Device > "$HOME/supply/other/scope"
[[ $(sample) == 'battery 12 -' ]]
print System > "$HOME/supply/other/scope"
[[ $(sample) == 'battery 65 -' ]]
[[ ! -e $HOME/.local ]]
print 'power advice fixtures passed'
