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

file_mode() {
  if stat -f '%Lp' "$1" >/dev/null 2>&1; then
    stat -f '%Lp' "$1"
  else
    stat -c '%a' "$1"
  fi
}

test_home="$TEMP_ROOT/home"
test_bin="$TEMP_ROOT/bin"
mkdir -p -- "$test_home" "$test_bin" "$test_home/.gemini"
touch "$test_bin/codex" "$test_bin/claude" "$test_bin/gemini" "$test_bin/opencode" "$test_bin/hermes"
chmod 700 "$test_bin"/*
print -- '# canonical context' >"$test_home/AGENTS.md"
print -- '# existing Gemini preferences' >"$test_home/.gemini/GEMINI.md"

HOME="$test_home" PATH="$test_bin:/opt/homebrew/bin:/usr/bin:/bin" /bin/zsh "$HELPER" --json >"$TEMP_ROOT/before.json"
rg -Fq '"id":"codex","available":true' "$TEMP_ROOT/before.json" || fail 'Codex detection missing'
rg -Fq '"id":"claude","available":true' "$TEMP_ROOT/before.json" || fail 'Claude detection missing'
rg -Fq '"adapterState":"missing","readiness":"adapter-needed"' "$TEMP_ROOT/before.json" || fail 'Claude adapter plan missing'
rg -Fq '"adapterState":"user-owned","readiness":"adapter-merge-needed"' "$TEMP_ROOT/before.json" || fail 'Gemini preservation state missing'

HOME="$test_home" PATH="$test_bin:/opt/homebrew/bin:/usr/bin:/bin" /bin/zsh "$HELPER" --apply >"$TEMP_ROOT/apply.out"
rg -Fq 'CREATE  [claude adapter]' "$TEMP_ROOT/apply.out" || fail 'Claude adapter was not created'
rg -Fq 'HOLD    [gemini adapter] existing user-owned file' "$TEMP_ROOT/apply.out" || fail 'Gemini file was not preserved'
rg -Fq '<!-- managed-by: workstation-agent-adapter-v1; adapter: claude -->' "$test_home/.claude/CLAUDE.md" || fail 'Claude marker missing'
[[ ! -e "$test_home/.local/state/workstation/agent-adapters/backups" ]] || fail 'unexpected Gemini backup before merge'

HOME="$test_home" PATH="$test_bin:/opt/homebrew/bin:/usr/bin:/bin" /bin/zsh "$HELPER" --apply --merge-existing >"$TEMP_ROOT/merge.out"
rg -Fq 'MERGED  [gemini adapter]' "$TEMP_ROOT/merge.out" || fail 'Gemini merge missing'
rg -Fq '<!-- managed-by: workstation-agent-adapter-v1; adapter: gemini -->' "$test_home/.gemini/GEMINI.md" || fail 'Gemini marker missing'
[[ -n "$(print -r -- "$test_home/.local/state/workstation/agent-adapters/backups"/gemini-*.md(N))" ]] || fail 'Gemini backup missing'

symlink_target="$TEMP_ROOT/unrelated-user-file"
print -- '# unrelated user content' >"$symlink_target"
chmod 640 "$symlink_target"
symlink_contents_before="$(<"$symlink_target")"
symlink_mode_before="$(file_mode "$symlink_target")"
rm -- "$test_home/.hermes/SOUL.md"
ln -s "$symlink_target" "$test_home/.hermes/SOUL.md"

HOME="$test_home" PATH="$test_bin:/opt/homebrew/bin:/usr/bin:/bin" /bin/zsh "$HELPER" --json >"$TEMP_ROOT/symlink.json"
rg -Fq '"adapterState":"unsafe","readiness":"adapter-unsafe"' "$TEMP_ROOT/symlink.json" || fail 'Symlink adapter was not classified as unsafe'
HOME="$test_home" PATH="$test_bin:/opt/homebrew/bin:/usr/bin:/bin" /bin/zsh "$HELPER" --apply --merge-existing >"$TEMP_ROOT/symlink.out"
rg -Fq 'HOLD    [hermes adapter] unsafe adapter entry' "$TEMP_ROOT/symlink.out" || fail 'Symlink adapter was not refused'
[[ "$(<"$symlink_target")" == "$symlink_contents_before" ]] || fail 'Symlink target content changed'
[[ "$(file_mode "$symlink_target")" == "$symlink_mode_before" ]] || fail 'Symlink target mode changed'
[[ -z "$(print -r -- "$test_home/.local/state/workstation/agent-adapters/backups"/hermes-*.md(N))" ]] || fail 'Symlink adapter was backed up'

hardlink_target="$TEMP_ROOT/hardlinked-user-file"
print -- '# hardlinked user content' >"$hardlink_target"
chmod 640 "$hardlink_target"
hardlink_contents_before="$(<"$hardlink_target")"
hardlink_mode_before="$(file_mode "$hardlink_target")"
rm -- "$test_home/.hermes/SOUL.md"
ln "$hardlink_target" "$test_home/.hermes/SOUL.md"

if HOME="$test_home" PATH="$test_bin:/opt/homebrew/bin:/usr/bin:/bin" /bin/zsh "$HELPER" --apply --merge-existing >"$TEMP_ROOT/hardlink.out" 2>&1; then
  fail 'Hard-linked adapter merge unexpectedly succeeded'
fi
rg -Fq 'refusing to merge unsafe adapter' "$TEMP_ROOT/hardlink.out" || fail 'Hard-linked adapter was not refused'
rg -Fq 'file has multiple hard links' "$TEMP_ROOT/hardlink.out" || fail 'Hard-link refusal reason missing'
[[ "$(<"$hardlink_target")" == "$hardlink_contents_before" ]] || fail 'Hard-link target content changed'
[[ "$(file_mode "$hardlink_target")" == "$hardlink_mode_before" ]] || fail 'Hard-link target mode changed'
[[ -z "$(print -r -- "$test_home/.local/state/workstation/agent-adapters/backups"/hermes-*.md(N))" ]] || fail 'Hard-linked adapter was backed up'

print -- 'agent-context tests: PASS'
