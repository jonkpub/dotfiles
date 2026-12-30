#!/bin/zsh
# Direct state transitions only. No owner, hardware probes or OS assertions.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
zmodload zsh/datetime
root=${0:A:h:h}
tmp=$(mktemp -d)
trap 'rm -r -- "$tmp"' EXIT
export HOME=${tmp:A} WORKSPACE_POWER_PROTOCOL=2
dir=$HOME/.local/share/workstation/service/power
mkdir -p "$dir" "$HOME/Downloads" "$HOME/bin"
cp "${WS:-$root/.build/workstation}" "$HOME/bin/workstation"
cat > "$HOME/bin/workspace-host" <<'MOCK'
#!/bin/sh
case "$1" in
  ac) exit "$(cat "$HOME/ac")" ;;
  battery) cat "$HOME/level" ;;
  until) [ "$2" = 1730 ] && cat "$HOME/deadline" ;;
  cpu) cat "$HOME/cpu" ;;
  *) exit 2 ;;
esac
MOCK
chmod +x "$HOME/bin/workspace-host"
ln -s workspace-host "$HOME/bin/workspace-assertion"
step() { "$HOME/bin/workstation" power-state "$HOME" "$1"; }
journal() { /usr/bin/plutil -extract "0.$1" raw -o - "$dir/sessions"; }
print 0 > "$HOME/ac"
touch "$HOME/Downloads/a.part"
for bad in awake-allzacz30 awake-allzaczfor0 awake-allzaczfor721 awake-allzaczuntil2400 awake-oncezallzaczfor30; do
  if step "$bad" 2>/dev/null; then exit 1; fi
done
[[ $(step awake-oncezallzdownloadszaczfor30) == 'awake 15 1 none' ]]
if [[ $OSTYPE == darwin* ]]; then
  [[ $(journal reason) == allzdownloadszac ]]
  (( $(journal deadline) == $(journal started) + 1800 ))
  id=$(journal id)
  [[ $(step extend-$id) == 'awake 15 1 none' ]]
  (( $(journal deadline) == $(journal started) + 2700 ))
  if step pause-$id 2>/dev/null; then exit 1; fi
fi
print 1 > "$HOME/ac"
[[ $(step tick) == 'off 86400 0 none' ]]
print 0 > "$HOME/ac"
[[ $(step tick) == 'off 86400 0 none' ]]
print $((EPOCHSECONDS+600)) > "$HOME/deadline"
[[ $(step awake-allzaczuntil1730) == 'awake 15 1 none' ]]
[[ $(<"$dir/sessions") == *\"deadline\":$(<"$HOME/deadline")* ]]
sed -E 's/"deadline":[0-9]+/"deadline":1/' "$dir/sessions" > "$dir/expired"
mv "$dir/expired" "$dir/sessions"
[[ $(step tick) == 'off 86400 0 none' ]]
[[ $(step awake-oncezallzaczdownloads) == 'awake 15 1 none' ]]
print 2 > "$HOME/ac"
[[ $(step tick) == 'off 86400 0 none' ]]
print 0 > "$HOME/ac"
[[ $(step tick) == 'off 86400 0 none' ]]
print 2 > "$HOME/ac"
[[ $(step awake-ac) == 'off 15 1 none' ]]
step stop >/dev/null
[[ $OSTYPE == darwin* ]] || exit 0
# A false conjunct settles a rule even when an earlier probe failed.
print 0 > "$HOME/level"
[[ $(step awake-comparezallzaczbattery50) == 'off 15 1 off' ]]
print 50 > "$HOME/level"
[[ $(step tick) == 'off 15 1 unknown' ]]
[[ $(step awake-comparezforever) == 'off 15 2 awake' ]]
[[ $(step display-comparezac) == 'off 15 3 unknown' ]]
[[ $(step display-comparezforever) == 'off 15 4 display' ]]
step stop >/dev/null
print 101 > "$HOME/level"
[[ $(step awake-comparezbelow50) == 'off 15 1 unknown' ]]
print 50 > "$HOME/level"
[[ $(step tick) == 'off 15 1 off' ]]
print 49 > "$HOME/level"
[[ $(step tick) == 'off 15 1 awake' ]]
step stop >/dev/null
print '100 10' > "$HOME/cpu"
[[ $(step awake-comparezallzcpu20zcpu60) == 'off 15 1 unknown' ]]
print '200 70' > "$HOME/cpu"
[[ $(step tick) == 'off 15 1 awake' ]]
print '300 100' > "$HOME/cpu"
[[ $(step tick) == 'off 15 1 off' ]]
print '400 bogus' > "$HOME/cpu"
[[ $(step tick) == 'off 15 1 unknown' ]]
step stop >/dev/null
export PATH="$HOME/bin:$PATH"
cat > "$HOME/bin/date" <<'MOCK'
#!/bin/sh
cat "$HOME/clock"
MOCK
chmod +x "$HOME/bin/date"
print 250000 > "$HOME/clock"
[[ $(step awake-comparezdaily23000600) == 'off 15 1 unknown' ]]
print 055959 > "$HOME/clock"
[[ $(step tick) == 'off 1 1 awake' ]]
print 060000 > "$HOME/clock"
[[ $(step tick) == 'off 60 1 off' ]]
print 'Combined deadlines, one-shot retirement and unknown power decisions passed'
