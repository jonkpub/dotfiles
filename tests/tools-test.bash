#!/usr/bin/env bash
set -euo pipefail
umask 077
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export HOME="$(cd "$tmp" && pwd -P)/test home"
mkdir -p "$HOME" "$tmp/fixture/bin"
cp "$repo/bin/tools" "$tmp/fixture/bin/"
cp "$repo/tools.lock" "$tmp/fixture/"
tool=$tmp/fixture/bin/tools
refuse() { if "$@" >"$tmp/log" 2>&1; then echo "Unexpected success: $*" >&2; exit 1; fi; }
for name in workstation blood-toolchain workstation-switchblade; do "$tool" "$name"; done
refuse "$tool" bogus --apply
refuse "$tool" workstation --verify
[[ ! -e $HOME/Projects ]]
ln -s "$tmp" "$HOME/Projects"
refuse "$tool" workstation --apply
unlink "$HOME/Projects"
dest="$HOME/Projects/personal/workstation"
mkdir -p "$dest/bin"
git -C "$dest" init -q
git -C "$dest" remote add origin https://github.com/jonkpub/workstation.git
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >"$HOME/ran"\n' >"$dest/bin/workspace"
chmod +x "$dest/bin/workspace"
git -C "$dest" add -A
git -C "$dest" -c user.name=Fixture -c user.email=fixture@example.invalid commit -qm 'local test'
refuse "$tool" workstation --apply
head=$(git -C "$dest" rev-parse HEAD)
printf 'workstation %s\n' "$head" >"$tmp/fixture/tools.lock"
"$tool" workstation --checkout-only --apply
"$tool" workstation --verify
[[ ! -e $HOME/ran ]]
"$tool" workstation --apply
grep -Fxq 'setup --host --apply' "$HOME/ran"
rm "$HOME/ran"
echo '# local' >>"$dest/bin/workspace"
refuse "$tool" workstation --apply
git -C "$dest" update-index --assume-unchanged bin/workspace
refuse "$tool" workstation --verify
refuse "$tool" workstation --apply
git -C "$dest" update-index --no-assume-unchanged bin/workspace
git -C "$dest" restore -- bin/workspace
git -C "$dest" update-index --skip-worktree bin/workspace
mv "$dest/bin/workspace" "$tmp/original"
ln -s "$tmp/original" "$dest/bin/workspace"
refuse "$tool" workstation --apply
unlink "$dest/bin/workspace"
mv "$tmp/original" "$dest/bin/workspace"
git -C "$dest" update-index --no-skip-worktree bin/workspace
"$tool" workstation --verify
git -C "$dest" remote set-url origin https://example.invalid/unrelated.git
refuse "$tool" workstation --apply
git -C "$dest" remote set-url origin https://github.com/jonkpub/workstation.git
printf 'workstation %s\n' "$head" >>"$tmp/fixture/tools.lock"
refuse "$tool" workstation --apply
printf 'workstation bad\n' >"$tmp/fixture/tools.lock"
refuse "$tool" workstation --apply
[[ ! -e $HOME/ran && $(git -C "$dest" rev-parse HEAD) == "$head" ]]
echo 'Tool preview, revision, origin and local-change checks passed'
