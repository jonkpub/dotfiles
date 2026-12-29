#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
root=${0:A:h:h}
ws=${WS:-$root/.build/workstation}
scratch=$(mktemp -d)
trap 'rm -r -- "$scratch" </dev/null' EXIT
export HOME=${scratch:A} GIT_CONFIG_NOSYSTEM=1 GIT_ALLOW_PROTOCOL=file
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="url.file://$HOME/.insteadOf" GIT_CONFIG_VALUE_0=https://github.com/anomalyco/
cd "$HOME"
for name in blood rune psychoscript anomaly-rune-ui thorn casket homebrew-tap; do
  branch=dev
  case $name in anomaly-rune-ui) branch=main;; homebrew-tap) branch=master;; esac
  git init -q -b "$branch" "$name.git"
  git -C "$name.git" -c user.name=test -c user.email=t@example.invalid commit --allow-empty -qm base
done
git init -q project
print 'ui.run()' > project/a.blood
git -C project add a.blood
monitor() { "$ws" monitor "$root" "$1" yes yes "${@:2}"; }
"$root/bin/workspace-service" --check >/dev/null
[[ ! -e $HOME/.local ]]
"$root/bin/workspace-pair"
key=$HOME/.local/share/workstation/service/key
cp "$key" saved
"$root/bin/workspace-pair"
cmp saved "$key"
chmod 644 "$key"
if "$root/bin/workspace-pair"; then exit 1; fi
chmod 600 "$key"
ln "$key" duplicate
if "$root/bin/workspace-pair"; then exit 1; fi
unlink duplicate
chmod 755 "$key:h"
if "$root/bin/workspace-pair"; then exit 1; fi
chmod 700 "$key:h"
"$root/bin/workspace-pair"
"$ws" monitor "$root" enroll yes no "$HOME/project" >/dev/null
[[ ! -e $HOME/.local/share/dev-stack ]]
if monitor enroll "$HOME/project" a.blood >/dev/null 2>&1; then exit 1; fi
monitor enroll "$HOME/project"
git init -q second
cp project/a.blood second/
git -C second add a.blood
monitor enroll "$HOME/second"
db=$HOME/.local/share/dev-stack/monitor.db
get_field() { sqlite3 "$db" "select json_extract(data,'$.$1') from monitor"; }
[[ $("$ws" scheduled "$root") == current ]]
[[ $(get_field 'projects[0].count') -gt 0 ]]
print 'ui.run()' > blood.git/api.blood
mkdir -p blood.git/skills/demo
print 'fixture' > blood.git/skills/demo/SKILL.md
git -C blood.git add api.blood skills
git -C blood.git -c user.name=test -c user.email=t@example.invalid commit -qm change
monitor sync >/dev/null
id=$(get_field 'findings[0].id')
[[ -n $id && $(get_field 'projects[0].cursors.blood') == $(git -C blood.git rev-parse HEAD) ]]
[[ $(get_field 'findings[1].id') != "$id" && -n $(get_field 'findings[1].id') ]]
sha=$(git -C blood.git rev-parse HEAD)
monitor approve blood "$sha" >/dev/null
[[ -L "$HOME/.agents/skills/blood-demo" ]]
monitor defer "$id" 3 >/dev/null
[[ $(get_field 'findings[0].state') == deferred ]]
monitor reopen "$id" >/dev/null
monitor resolve "$id" >/dev/null
[[ $(get_field 'findings[0].state') == resolved ]]
monitor history "$(get_field 'projects[0].id')" blood 1 >/dev/null
[[ $(get_field 'findings[0].state') == resolved && -z $(get_field 'findings[2].id') ]]
print 'changed' > blood.git/skills/demo/SKILL.md
git -C blood.git -c user.name=test -c user.email=t@example.invalid commit -qam updated
monitor sync >/dev/null
monitor approve blood "$(git -C blood.git rev-parse HEAD)" >/dev/null
monitor rollback blood "$sha" >/dev/null
[[ $(<"$HOME/.agents/skills/blood-demo/SKILL.md") == fixture ]]
tip=$(get_field 'projects[0].cursors.blood')
cached="$(get_field sources.blood.snapshot)/skills/demo/SKILL.md"
cp "$cached" pristine
print 'modified locally' > "$cached"
if monitor sync >/dev/null; then exit 1; fi
[[ $(get_field 'projects[0].cursors.blood') == "$tip" ]]
cp pristine "$cached"
monitor sync >/dev/null
cp "$db" saved-monitor
print 'invalid database' > "$db"
if monitor sync >/dev/null 2>&1; then exit 1; fi
[[ $(<"$db") == 'invalid database' ]]
cp saved-monitor "$db"
mv blood.git offline
if monitor sync >/dev/null; then exit 1; fi
[[ $(get_field 'projects[0].cursors.blood') == "$tip" ]]
[[ $(sqlite3 "$db" 'pragma integrity_check') == ok ]]
print 'Git and SQLite monitor passed'

if [[ -x $root/.build/blood-bin/btoml ]]; then
  export PATH="$root/.build/blood-bin:$PATH"
  mv offline blood.git
  mkdir project/.agents
  cat > project/.agents/upstream.toml <<'TOML'
version = 1
[[watch]]
id = "unicode"
implementation = "a.blood"
upstream = "blood"
keywords = ["file"]
reason = "Fixture"
review_when = "Test compatibility folding"
TOML
  git -C project add .agents/upstream.toml
  print 'ﬁLE' > blood.git/guide.md
  git -C blood.git add guide.md
  git -C blood.git -c user.name=test -c user.email=t@example.invalid commit -qm unicode
  monitor sync >/dev/null
  [[ $(get_field 'findings[2].watch') == unicode && $(get_field 'findings[2].change.next') == 'ﬁLE' ]]
  print 'Manual TOML and Unicode matching passed'
fi
