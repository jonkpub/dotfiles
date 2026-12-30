#!/bin/zsh
# Compile a private copy with the sole exec path replaced. Never run real pmset.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
[[ $OSTYPE == darwin* ]] || exit 0
repo=${0:A:h:h}
ws=${WS:-$repo/.build/workstation}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/transitions.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
export HOME=${tmp:A} TZ=Pacific/Honolulu
dir=$HOME/.local/share/workstation/service/power
helper=$HOME/.build/workspace-transitions
mkdir "$HOME/.build"
cd "$HOME"
sed 's@"/usr/bin/pmset"@"./fixture"@; s/TIMEOUT_MS = 40000/TIMEOUT_MS = 500/' \
  "$repo/native/workspace-transitions.c" > fixture.c
if grep -q /usr/bin/pmset fixture.c; then exit 1; fi
grep -q 'execle("./fixture"' fixture.c
cc -O2 -Wall -Wextra -Werror fixture.c -o "$helper"
cat > fixture <<'SH'
#!/bin/sh
[ "$*" = "-g log" ] && [ "$LC_ALL" = C ] || exit 1
echo call >> calls
case "$(cat mode)" in
  deny) cat rows; echo PRIVATE >&2; exit 0 ;;
  slow) cat rows; exec /bin/sleep 5 ;;
  closed) exec >/dev/null 2>&1; exec /bin/sleep 5 ;;
  long) printf '%065536d\n' 0 ;;
  partial) printf PRIVATE ;;
  fail) cat rows; exit 1 ;;
  wide) printf '%09000d\n' 0; cat rows ;;
  large)
    # More than 64 MiB of synthetic retained history before the window.
    awk 'BEGIN { for (i=0; i<17000; i++) printf "2024-02-28 00:00:00 +0000 Assertions %04096d\n", i }'
    cat rows ;;
  capped) cat rows; printf '%020000d\n' 0 ;;
  normal) cat rows ;;
esac
SH
chmod +x fixture
report() { "$ws" power-transitions "$HOME" 2>&1; }
[[ $(report) == *'Logs not queried'* && ! -e $dir && ! -e calls ]]
mkdir -p "$dir"
begin=1709164800 # 2024-02-29 00:00 UTC
end=$((begin+604800))
trial=$dir/power-trial
for invalid in "expired 1 awake $begin $((end+1)) 0 0 0 0 0 0" \
    "running 1 awake 9000000000 9000604800 0 0 0 0 0 0" \
    "ended 1 awake $begin $end 0 0 0 0 0 0"; do
  print -r -- "$invalid" > "$trial"
  [[ $(report) == *'Logs not queried'* && ! -e calls ]]
done
print "expired 1 awake $begin $end 0 0 0 0 0 0" > "$trial"
cp "$trial" before
mv "$helper" saved
[[ $(report) == *'access or format unknown'* && ! -e calls ]]
mv saved "$helper"
print normal > mode
cat > rows <<'LOG'
2024-02-29 00:59:59 +0100 Sleep Entering Sleep state due to 'Idle Sleep': Using AC (Charge:84%)
2024-02-28 19:00:00 -0500 Sleep   Entering Sleep state due to 'Clamshell Sleep': Using Batt (Charge:80%)
2024-02-29 05:31:00 +0530 DarkWake DarkWake from Deep Idle [PRIVATE] : Using BATT (Charge:78%)
2024-02-29 00:02:00 +0000 Wake Wake from Normal Sleep [PRIVATE] :	Using AC
2024-02-29 00:03:00 +0000 Notification Display is turned off
2024-02-29 00:04:00 +0000 Notification Display is turned on
2024-02-29 00:05:00 +0000 Notification Screen is locked
2024-02-29 00:06:00 +0000 Assertions PRIVATE Sleep Entering Sleep state due to 'Clamshell Sleep': Using AC
2024-02-29 00:07:00 +0000 Wake Requests [PRIVATE]
2024-03-07 00:00:00 +0000 Notification Screen is unlocked
2024-02-30 00:00:00 +0000 Notification Screen is unlocked
2024-03-01 24:00:00 +0000 Notification Screen is unlocked
2024-03-01 00:00:00 +1460 Notification Screen is unlocked
2024-03-01 00:00:00 UTC Notification Screen is unlocked
LOG
out=$(report)
[[ $out == *'rows in window: 8 of 10 scanned'*'rejected rows across scan: 4'* ]]
[[ $out != *Unix* && $out != *"$begin"* && $out != *"$((begin+420))"* ]]
print wide > mode
[[ $(report) == "$out" ]]
print normal > mode
[[ $out == *'sleep entries 1 (clamshell 1)'*'full wakes 1'*'dark wakes 1'*'AC 1'*'battery 2'* ]]
[[ $out == *'on 1'*'off 1'*'lock 1'*'unlock 0'* && $out != *PRIVATE* ]]
cmp before "$trial"
print "ended 1 awake $begin $end $((begin+60)) 0 0 0 0 0 legacy" > "$trial"
[[ $(report) == *'capped at last sample'*'full wakes 0'*'dark wakes 1'* ]]
rm "$trial"
print '[{"id":1,"scope":"awake","reason":"week","mode":"compare","started":1709164800,"deadline":1709769600}]' > "$dir/sessions"
[[ $(report) == *'full wakes 1'* ]]
mv fixture absent
[[ $(report) == *'access or format unknown'* ]]
mv absent fixture
for scenario in deny fail partial long slow closed; do
  print "$scenario" > mode
  out=$(report)
  [[ $out != *PRIVATE* && $out != *'sleep entries'* ]]
  case $scenario in
    deny|fail) [[ $out == *'access or format unknown'* ]] ;;
    long) [[ $out == *'(limit)'* ]] ;;
    slow|closed) [[ $out == *'(timeout)'* ]] ;;
    partial) [[ $out == *'(partial)'* ]] ;;
  esac
done
# Use the production budget for the volume test, then lower the byte cap
# to exercise truncation after valid rows without streaming 256 MiB.
sed 's/TIMEOUT_MS = 500/TIMEOUT_MS = 40000/' fixture.c > volume.c
cc -O2 -Wall -Wextra -Werror volume.c -o "$helper"
print large > mode
[[ $(report) == *'rows in window: 8 of 17010 scanned'*'full wakes 1'* ]]
sed 's/LIMIT = 256 \* 1024 \* 1024/LIMIT = 16384/' fixture.c > capped.c
cc -O2 -Wall -Wextra -Werror capped.c -o "$helper"
print capped > mode
out=$(report)
[[ $out == *'(limit)'* && $out != *'sleep entries'* ]]
print normal > mode
: > rows
[[ $(report) == *'event counts unknown'* ]]
[[ ! -e $dir/owner && ! -e $dir/lock && ! -e $trial ]]
print 'power transitions fixtures passed'
