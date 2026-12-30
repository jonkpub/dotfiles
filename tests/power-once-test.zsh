#!/bin/zsh
# Drive the state machine directly. Never acquire a system assertion.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
root=${0:A:h:h}
ws=${WS:-$root/.build/workstation}
tmp=$(mktemp -d)
export HOME=${tmp:A} WORKSPACE_POWER_PROTOCOL=2 PATH="$tmp:$PATH"
trap 'rm -r -- "$tmp"' EXIT
dir=$HOME/.local/share/workstation/service/power
mkdir -p "$dir" "$HOME/Downloads"
state_step() { "$ws" power-state "$root" "$1"; }
for invalid in awake-oncezdownloads awake-oncezac awake-oncezforever awake-oncezapp00; do
  if state_step "$invalid" 2>/dev/null; then exit 1; fi
done
touch "$HOME/Downloads/job.part"
[[ $(state_step awake-oncezdownloads) == 'awake 15 1 none' ]]
id=$(sed -E 's/.*"id":([0-9]+).*/\1/' "$dir/sessions")
[[ $id == <-> ]]
if state_step "pause-$id" 2>/dev/null; then exit 1; fi
[[ $(state_step awake-forever) == 'awake 15 2 none' ]]
mv "$HOME/Downloads/job.part" "$HOME/Downloads/job"
[[ $(state_step tick) == 'awake 86400 1 none' ]]
touch "$HOME/Downloads/new.part"
[[ $(state_step tick) == 'awake 86400 1 none' ]]
state_step stop >/dev/null
cat > "$HOME/ps" <<'MOCK'
#!/bin/sh
test ! -e "$HOME/started" || echo /Applications/Test/Code
MOCK
chmod +x "$HOME/ps"
touch "$HOME/started"
[[ $(state_step awake-oncezapp436f6465) == 'awake 15 1 none' ]]
unlink "$HOME/started"
[[ $(state_step tick) == 'off 86400 0 none' ]]
touch "$HOME/started"
[[ $(state_step tick) == 'off 86400 0 none' ]]
[[ $("$ws" monitor "$root" power no no owners) == *'Sleep inhibitors'* ]]
print 'Single-run app and download completion, overlap and no rearming passed'
