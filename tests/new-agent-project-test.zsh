#!/bin/zsh

emulate -LR zsh
setopt errexit nounset pipefail

ROOT="${0:A:h:h}"
HELPER="$ROOT/bin/new-agent-project"
TEMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/new-agent-project-test.XXXXXX")"
TEMP_ROOT="${TEMP_ROOT:A}"
trap 'rm -rf -- "$TEMP_ROOT"' EXIT INT TERM

fail() {
  print -u2 -- "FAIL: $*"
  exit 1
}

test_home="$TEMP_ROOT/home"
mkdir -p -- "$test_home"

HOME="$test_home" zsh "$HELPER" --kind scratch --name test-idea >"$TEMP_ROOT/scratch-dry-run.out"
[[ ! -e "$test_home/Projects" ]] || fail "scratch dry run changed the filesystem"
grep -Fq 'Dry run complete; no files were changed.' "$TEMP_ROOT/scratch-dry-run.out" || fail "missing scratch dry-run confirmation"

HOME="$test_home" zsh "$HELPER" --kind scratch --name test-idea --apply >"$TEMP_ROOT/scratch-apply.out"
scratch_target="$test_home/Projects/_scratch/$(date -u '+%Y-%m')-test-idea"
[[ -f "$scratch_target/README.md" ]] || fail "scratch README was not created"
[[ ! -d "$scratch_target/.git" ]] || fail "scratch project unexpectedly initialized Git"
if stat -f '%Lp' "$scratch_target" >/dev/null 2>&1; then
  scratch_mode="$(stat -f '%Lp' "$scratch_target")"
else
  scratch_mode="$(stat -c '%a' "$scratch_target")"
fi
[[ "$scratch_mode" == '700' ]] || fail "scratch project was not created private"

HOME="$test_home" zsh "$HELPER" --kind project --area labs --name durable-test --apply >"$TEMP_ROOT/project-apply.out"
project_target="$test_home/Projects/labs/durable-test"
[[ -f "$project_target/README.md" ]] || fail "durable project README was not created"
[[ -d "$project_target/.git" ]] || fail "durable project did not initialize Git"

if HOME="$test_home" zsh "$HELPER" --kind project --area labs --name durable-test --apply >"$TEMP_ROOT/reuse.out" 2>&1; then
  fail "expected existing target refusal"
fi
grep -Fq 'target already exists' "$TEMP_ROOT/reuse.out" || fail "missing existing-target refusal"

linked_area_home="$TEMP_ROOT/linked-area-home"
linked_area_destination="$TEMP_ROOT/linked-area-destination"
mkdir -p -- "$linked_area_home/Projects" "$linked_area_destination"
ln -s -- "$linked_area_destination" "$linked_area_home/Projects/shared"
if HOME="$linked_area_home" zsh "$HELPER" --kind project --area shared --name linked-test --apply >"$TEMP_ROOT/linked-area.out" 2>&1; then
  fail "expected linked area ancestor refusal"
fi
[[ ! -e "$linked_area_destination/linked-test" ]] || fail "linked area ancestor received a project"
grep -Fq 'unsafe linked, shared, or non-directory ancestor' "$TEMP_ROOT/linked-area.out" || fail "missing linked-area refusal"

shared_area_home="$TEMP_ROOT/shared-area-home"
mkdir -p -- "$shared_area_home/Projects/shared"
chmod 777 "$shared_area_home/Projects/shared"
if HOME="$shared_area_home" zsh "$HELPER" --kind project --area shared --name shared-test --apply >"$TEMP_ROOT/shared-area.out" 2>&1; then
  fail "expected writable shared area refusal"
fi
[[ ! -e "$shared_area_home/Projects/shared/shared-test" ]] || fail "writable shared area received a project"
grep -Fq 'unsafe linked, shared, or non-directory ancestor' "$TEMP_ROOT/shared-area.out" || fail "missing shared-area refusal"

linked_readme_home="$TEMP_ROOT/linked-readme-home"
linked_readme_target="$linked_readme_home/Projects/labs/linked-readme"
protected_file="$TEMP_ROOT/protected-file"
mkdir -p -- "$linked_readme_target"
print -- 'preserve this content' >"$protected_file"
ln -s -- "$protected_file" "$linked_readme_target/README.md"
if HOME="$linked_readme_home" zsh "$HELPER" --kind project --area labs --name linked-readme --apply >"$TEMP_ROOT/linked-readme.out" 2>&1; then
  fail "expected linked README target refusal"
fi
[[ "$(<"$protected_file")" == 'preserve this content' ]] || fail "linked README target was overwritten"
grep -Fq 'target already exists' "$TEMP_ROOT/linked-readme.out" || fail "missing linked-README target refusal"

if HOME="$test_home" zsh "$HELPER" --kind project --name 'Not A Slug' >"$TEMP_ROOT/slug.out" 2>&1; then
  fail "expected invalid-slug refusal"
fi
grep -Fq 'lowercase letters, digits, and hyphens' "$TEMP_ROOT/slug.out" || fail "missing invalid-slug refusal"

print -- 'new-agent-project tests: PASS'
