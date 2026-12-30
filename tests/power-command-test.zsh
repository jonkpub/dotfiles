#!/bin/zsh
# Only a mock owner receives these requests. No desktop assertions are taken.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
source_root=${0:A:h:h}
source_ws=${WS:-$source_root/.build/workstation}
source_ws=${source_ws:A}
tmp=$(mktemp -d)
tmp=${tmp:A}
export HOME=$tmp
trap 'rm -r -- "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/.build"
cp "$source_root/bin/workspace-awake" "$tmp/bin/"
run=$tmp/bin/workspace-awake
cat > "$tmp/bin/workspace-host" <<'MOCK'
#!/bin/zsh
setopt errexit nounset
[[ $# == 3 && $2 == "$HOME/.build/workstation" ]]
case $1 in
  rpc-id)
    [[ $3 == (awake|display)-ownerz<1-> ]]
    print -r -- "start $3" >> "$HOME/log"
    if [[ -e $HOME/deny ]]; then exit 1; fi
    if [[ -e $HOME/bad ]]; then print '123-end'; exit 0; fi
    id=${3#*ownerz}
    touch "$HOME/grant-$id"
    print "$id" ;;
  rpc)
    [[ $3 == end-<1-> && -e $HOME/grant-${3#end-} ]]
    unlink "$HOME/grant-${3#end-}"
    print -r -- "$3" >> "$HOME/log" ;;
  *) exit 2 ;;
esac
MOCK
chmod +x "$tmp/bin/workspace-host"
cd "$tmp"
if "$run" --display -- 2>/dev/null; then exit 1; fi
if "$run" --bad touch bad-option 2>/dev/null; then exit 1; fi
[[ ! -e log && ! -e bad-option ]]
print granted >input
[[ $("$run" -- /bin/cat <input) == granted ]]
[[ $(<log) == 'start awake-ownerz'<1->$'\nend-'<1-> ]]
# Check pipe input, spaces, literal shell syntax, exit status and isolated leases.
print streamed | "$run" /bin/cat >output
[[ $(<output) == streamed ]]
: >log
arg='spaces * $(touch unsafe)'
result=0
"$run" --display -- /bin/sh -c 'printf "%s" "$1"; exit 37' sh "$arg" >output || result=$?
[[ $result == 37 && $(<output) == "$arg" && ! -e unsafe ]]
[[ $(<log) == 'start display-ownerz'<1->$'\nend-'<1-> ]]
result=0
"$run" -- "$tmp/no-such-command" >/dev/null 2>&1 || result=$?
[[ $result == 127 ]]
for reason in deny bad; do
  touch "$reason"
  : >log
  result=0
  "$run" -- touch ran 2>/dev/null || result=$?
  [[ $result == 125 && ! -e ran && $(<log) != *end-* ]]
  unlink "$reason"
done
: >log
"$run" -- /bin/sh -c 'trap "sleep .15; touch finished; exit 19" TERM; touch ready; for i in 1 2 3 4 5; do sleep 1; done' &
wrapper=$!
for _ in {1..100}; do [[ ! -e ready ]] || break; sleep 0.03; done
[[ -e ready && -e grant-$wrapper ]]
"$run" --display -- true
[[ -e grant-$wrapper ]]
kill -TERM "$wrapper"
result=0
wait "$wrapper" || result=$?
[[ -e finished && $result == 19 && ! -e grant-$wrapper ]]
[[ $(tail -1 log) == end-$wrapper ]]
grants=(grant-*(N))
[[ $#grants == 0 ]]
print 'Command lifetime, grant failures, input, arguments, exit status, concurrent leases and signal cleanup passed'

# Exercise the actual serialized owner and Blood model with fake OS providers.
# An unrelated timed session must survive both successful and refused commands.
host=$tmp/bin/workspace-host
ws=$tmp/.build/workstation
cp "$source_root/bin/workspace-host" "$host"
cp "$source_ws" "$ws"
cat > "$tmp/bin/systemd-inhibit" <<'MOCK'
#!/bin/sh
if [ -e "$HOME/no-grant" ]; then
  touch "$HOME/provider-started"
  exec /bin/cat >/dev/null
fi
echo acquired >> "$HOME/helpers"
echo held
cat
echo released >> "$HOME/helpers"
MOCK
chmod +x "$tmp/bin/systemd-inhibit"
cp "$tmp/bin/systemd-inhibit" "$tmp/.build/workspace-assertion"
export PATH="$tmp/bin:$PATH"
trap '"$host" stop || true; sleep 0.2; rm -r -- "$tmp"' EXIT
"$host" rpc "$ws" awake-30
manual=$("$host" list)
[[ $manual == *'"reason":"30"'* ]]
"$run" -- /bin/sh -c '"$HOME/bin/workspace-host" list >"$HOME/live"' sensitive-argument
[[ $(<live) == *'"mode":"owner"'* && $(<live) != *sensitive-argument* ]]
[[ $("$host" list) == "$manual" ]]
# If a wrapper dies without sending end-ID, its PID is no longer an owner.
sleep 10 &
holder=$!
lease=$("$host" rpc-id "$ws" "awake-ownerz$holder")
[[ $lease == <1-> && $("$host" list) == *'"mode":"owner"'* ]]
kill -TERM "$holder"
wait "$holder" || true
# Trigger immediate reconciliation through another short command.
"$run" -- true
[[ $("$host" list) == "$manual" ]]
mkdir -p .local/share/workstation/features
touch .local/share/workstation/features/power.off
result=0
"$run" -- touch ran 2>/dev/null || result=$?
[[ $result == 125 && ! -e ran && $("$host" list) == "$manual" ]]
if "$host" rpc "$ws" awake-15 2>/dev/null; then exit 1; fi
if "$ws" power-state "$tmp" awake-15 2>/dev/null; then exit 1; fi
[[ $("$host" list) == "$manual" && $(<helpers) == acquired ]]
manual_id=$(print -r -- "$manual" | sed -E 's/.*"id":([0-9]+).*/\1/')
[[ $manual_id == <1-> ]]
"$host" rpc "$ws" "end-$manual_id"
[[ $("$host" list) == '[]' ]]
"$host" stop
[[ $(<helpers) == $'acquired\nreleased' ]]
# A provider that starts but never confirms a grant must keep the command from running.
unlink .local/share/workstation/features/power.off
touch no-grant
result=0
"$run" -- touch ran 2>/dev/null || result=$?
[[ $result == 125 && -e provider-started && ! -e ran && $(<helpers) == $'acquired\nreleased' ]]
print 'Real Blood command lease ID, feature pause and shared helper release passed'
