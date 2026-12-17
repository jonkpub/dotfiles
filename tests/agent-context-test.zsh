#!/bin/zsh

emulate -LR zsh
setopt errexit nounset pipefail

ROOT="$0:A:h:h"
HELPER="$ROOT/bin/agent-context"
TEMP_ROOT="$(mktemp -d "$TMPDIR/agent-context-test.XXXXXX")"
TEMP_ROOT="$TEMP_ROOT:A"
trap 'rm -rf -- "$TEMP_ROOT"' EXIT INT TERM

fail() {
  print -u2 -- "FAIL: $*"
  exit 1
}

test_home="$TEMP_ROOT/home"
test_bin="$TEMP_ROOT/bin"
test_state="$test_home/.local/state"
mkdir -p -- "$test_home" "$test_bin" "$test_home/.gemini"
touch "$test_bin/codex" "$test_bin/claude" "$test_bin/gemini" "$test_bin/opencode" "$test_bin/hermes"
print -- '#!/bin/sh' >"$test_bin/date"
print -- "printf '%s\\n' 20200101T000000Z" >>"$test_bin/date"
chmod 700 "$test_bin"/*
print -- '# canonical context' >"$test_home/AGENTS.md"
print -- '# existing Gemini preferences' >"$test_home/.gemini/GEMINI.md"

HOME="$test_home" XDG_STATE_HOME="$test_state" PATH="$test_bin:/opt/homebrew/bin:/usr/bin:/bin" /bin/zsh "$HELPER" --json >"$TEMP_ROOT/before.json"
rg -Fq '"id":"codex","available":true' "$TEMP_ROOT/before.json" || fail 'Codex detection missing'
rg -Fq '"id":"claude","available":true' "$TEMP_ROOT/before.json" || fail 'Claude detection missing'
rg -Fq '"adapterState":"missing","readiness":"adapter-needed"' "$TEMP_ROOT/before.json" || fail 'Claude adapter plan missing'
rg -Fq '"adapterState":"user-owned","readiness":"adapter-merge-needed"' "$TEMP_ROOT/before.json" || fail 'Gemini preservation state missing'

HOME="$test_home" XDG_STATE_HOME="$test_state" PATH="$test_bin:/opt/homebrew/bin:/usr/bin:/bin" /bin/zsh "$HELPER" --apply >"$TEMP_ROOT/apply.out"
rg -Fq 'CREATE  [claude adapter]' "$TEMP_ROOT/apply.out" || fail 'Claude adapter was not created'
rg -Fq 'HOLD    [gemini adapter] existing user-owned file' "$TEMP_ROOT/apply.out" || fail 'Gemini file was not preserved'
rg -Fq '<!-- managed-by: workstation-agent-adapter-v1; adapter: claude -->' "$test_home/.claude/CLAUDE.md" || fail 'Claude marker missing'
backup_dir="$test_state/workstation/agent-adapters/backups"
[[ ! -e "$backup_dir" ]] || fail 'unexpected Gemini backup before merge'

mkdir -p -- "$backup_dir"
attack_target="$TEMP_ROOT/attack-target.md"
print -- 'target must remain unchanged' >"$attack_target"
ln -s -- "$attack_target" "$backup_dir/gemini-20200101T000000Z.md"

HOME="$test_home" XDG_STATE_HOME="$test_state" PATH="$test_bin:/opt/homebrew/bin:/usr/bin:/bin" /bin/zsh "$HELPER" --apply --merge-existing >"$TEMP_ROOT/merge.out"
rg -Fq 'MERGED  [gemini adapter]' "$TEMP_ROOT/merge.out" || fail 'Gemini merge missing'
rg -Fq '<!-- managed-by: workstation-agent-adapter-v1; adapter: gemini -->' "$test_home/.gemini/GEMINI.md" || fail 'Gemini marker missing'
rg -Fqx 'target must remain unchanged' "$attack_target" || fail 'pre-created backup link was followed'
backup_files=("$backup_dir"/gemini-*-*.md(N.))
(( $#backup_files == 1 )) || fail 'unique Gemini backup missing'
rg -Fqx '# existing Gemini preferences' "$backup_files[1]" || fail 'Gemini backup content changed'

print -- '# second Gemini preferences' >"$test_home/.gemini/GEMINI.md"
HOME="$test_home" XDG_STATE_HOME="$test_state" PATH="$test_bin:/opt/homebrew/bin:/usr/bin:/bin" /bin/zsh "$HELPER" --apply --merge-existing >"$TEMP_ROOT/second-merge.out"
backup_files=("$backup_dir"/gemini-*-*.md(N.))
(( $#backup_files == 2 )) || fail 'repeated merges did not create distinct backups'

unsafe_state="$TEMP_ROOT/unsafe-state"
mkdir -- "$unsafe_state"
chmod 0777 "$unsafe_state"
print -- '# unsafe-state Gemini preferences' >"$test_home/.gemini/GEMINI.md"
if HOME="$test_home" XDG_STATE_HOME="$unsafe_state" PATH="$test_bin:/opt/homebrew/bin:/usr/bin:/bin" /bin/zsh "$HELPER" --apply --merge-existing >"$TEMP_ROOT/unsafe-merge.out" 2>"$TEMP_ROOT/unsafe-merge.err"; then
  fail 'merge accepted a lower-trust-writable state directory'
fi
rg -Fqx '# unsafe-state Gemini preferences' "$test_home/.gemini/GEMINI.md" || fail 'failed backup still modified Gemini adapter'

private_state="$TEMP_ROOT/private-state"
linked_state="$TEMP_ROOT/linked-state"
mkdir -- "$private_state"
chmod 0700 "$private_state"
ln -s -- "$private_state" "$linked_state"
if HOME="$test_home" XDG_STATE_HOME="$linked_state" PATH="$test_bin:/opt/homebrew/bin:/usr/bin:/bin" /bin/zsh "$HELPER" --apply --merge-existing >"$TEMP_ROOT/linked-merge.out" 2>"$TEMP_ROOT/linked-merge.err"; then
  fail 'merge accepted a symlinked state directory'
fi
rg -Fqx '# unsafe-state Gemini preferences' "$test_home/.gemini/GEMINI.md" || fail 'symlinked state still modified Gemini adapter'

print -- 'agent-context tests: PASS'
