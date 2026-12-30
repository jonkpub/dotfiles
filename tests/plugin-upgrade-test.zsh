#!/bin/zsh -f
# A private checkout, synthetic key, local launcher and mock service only.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
repo=${0:A:h:h}
source "$repo/bin/switchblade-release.zsh"
tmp=$(mktemp -d "$repo/.plugin-test.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
root="$tmp/test checkout"
export HOME="$tmp/home" PATH="$root/bin:/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin"
unset SWITCHBLADE_HOME SWITCHBLADE_CONTROL_SOCK
export live=$HOME/.config/switchblade/extensions/dotfiles
export state=$HOME/.local/share/workstation/service
export receipt=$state/plugin.sha256 unit=$HOME/unit
# Synthetic credentials and injection canaries, never real secret values.
export GH_TOKEN=fixture-only OPENAI_API_KEY=fixture-only SSH_AUTH_SOCK=/fixture-not-a-socket
export DOTFILES_AUTH_CANARY=fixture-only PYTHONPATH=/fixture-not-a-python-path
mkdir -p "$root"/{bin,lib,.build,integrations/switchblade} "$state"
cd "$root"
cp "$repo"/bin/workspace-{switchblade,pair} bin/
cp "$repo"/lib/{workspace-plugin.py,workspace_pair.py,workspace-key.zsh,workspace-private-key.py,private_files.py} lib/
touch bin/{build-switchblade,switchblade-release.zsh} integrations/switchblade/plugin.blood
print -rn -- ${(l:64::a:)${:-a}} > "$state/key"
cat > bin/switchblade <<'SH'
#!/bin/zsh -f
set -eu
# Fixture behavior is on disk, not in inherited native subprocess variables.
original_home=${0:A:h:h:h}/home
fault=$(<"$original_home/fixture-fault")
live=$original_home/.config/switchblade/extensions/dotfiles
unit=$original_home/unit
[[ -z ${GH_TOKEN+x}${OPENAI_API_KEY+x}${SSH_AUTH_SOCK+x}${DOTFILES_AUTH_CANARY+x}${PYTHONPATH+x} ]] || {
  touch "$original_home/native-env-leaked"; exit 77
}
[[ "$HOME" != "$original_home" && "$HOME" == "$SWITCHBLADE_HOME" &&
   "$TMPDIR" == "$HOME" && "$XDG_CONFIG_HOME" == "$HOME/config" &&
   "$XDG_DATA_HOME" == "$HOME/data" && "$XDG_CACHE_HOME" == "$HOME/cache" &&
   "$XDG_STATE_HOME" == "$HOME/state" ]] || { touch "$original_home/native-home-leaked"; exit 78; }
if [[ $1 == --version ]]; then
  if [[ $fault == version ]]; then print 'switchblade 0.0.2 (stable)'; else print 'switchblade 0.0.1 (local)'; fi
  exit
fi
[[ $1 == ext ]]
if [[ $2 == validate ]]; then
  [[ $fault != validate ]]
  exit
fi
[[ $2 == install && $4 == --yes ]]
dest=$SWITCHBLADE_HOME/config/extensions/dotfiles
mkdir -p "$dest"
cp "$3/plugin.wasm" "$dest/"
[[ $fault != partial ]] || exit 9
cp "$3/switchblade.toml" "$dest/"
case $fault in
  corrupt) print wrong >> "$dest/plugin.wasm" ;;
  parent) mv "${live:h}" "${live:h}.old"; ln -s "$HOME/other" "${live:h}" ;;
  race) print concurrent >> "$live/plugin.wasm" ;;
  binary) print changed >> .build/workstation ;;
  unit) print personal > "$unit" ;;
  public) chmod 755 "$dest"; chmod 644 "$dest/plugin.wasm" "$dest/switchblade.toml" ;;
esac
SH
cat > bin/workspace-service <<'SH'
#!/bin/zsh -f
set -eu
print -r -- "$1" >> "$HOME/log"
if [[ $1 == --check ]]; then
  print -r -- "$HOME/unit"
  print service
  [[ $fault != check ]]
  exit
fi
[[ $1 == --apply ]]
cmp integrations/switchblade/switchblade.toml "$live/switchblade.toml"
if [[ -f $HOME/expected ]]; then cmp "$HOME/expected" "$receipt"; else [[ ! -e $receipt ]]; fi
case $fault in
  restart) exit 2 ;;
  publish) dirs=("$state"/plugin-*(/om[1])); print personal > "$dirs[1]/retired" ;;
  lost) rm "$receipt" ;;
  changed) print concurrent > "$receipt" ;;
  edit) print concurrent >> "$live/plugin.wasm"; exit 3 ;;
  extra) print personal > "$live/extra"; exit 4 ;;
  redirect) mv "$live" "$live.moved"; ln -s "$HOME/other" "$live"; exit 5 ;;
esac
bin/workspace-query summary --wait
SH
cat > bin/workspace-query <<'SH'
#!/bin/zsh -f
[[ "$*" == 'summary --wait' && $fault != summary ]]
SH
touch .build/workstation
chmod +x bin/* .build/workstation
release() {
  print "$1" > integrations/switchblade/switchblade.toml
  printf '\0asm%s%s' "$1" ${(r:64::~:)${:-DOTFILES_LOCAL_KEY_V1}} > .build/switchblade-template.wasm
  local digest
  digest=$(switchblade_sha256 .build/switchblade-template.wasm)
  print "v0.0.1 ${(l:40::b:)${:-b}} $digest" > .build/switchblade-sdk
}
apply() {
  print -r -- "${1:-ok}" > "$HOME/fixture-fault"
  fault=${1:-ok} bin/workspace-switchblade --apply > "$HOME/output" 2>&1
}
fail() {
  if apply "$1"; then print -u2 "Unexpected success: $1"; exit 1; fi
}
same() {
  cmp "$receipt" "$HOME/expected"
  diff -r "$live" "$HOME/old"
}
release one
print ok > "$HOME/fixture-fault"
bin/workspace-switchblade --preview >/dev/null
[[ ! -e "$HOME/native-env-leaked" && ! -e "$HOME/native-home-leaked" && ! -e "$HOME/log" ]]
layout_path=$HOME/.config/switchblade/widgets.tsv
fail check
chmod -x .build/workstation
fail binary
chmod +x .build/workstation
for faultcase in version validate partial corrupt restart summary; do
  fail "$faultcase"
  [[ ! -e $live && ! -e $receipt && ! -e $layout_path ]]
done
# A future native installer may explicitly emit a mode broader than umask.
# Refuse before publish OR service enable, not only on subsequent launcher start.
: > "$HOME/log"
fail public
[[ ! -e $live && ! -e $receipt && ! -e $layout_path ]]
! grep -qx -- --apply "$HOME/log"
apply || { cat "$HOME/output"; exit 1; }
[[ ! -s $HOME/output ]] || { cat "$HOME/output"; exit 1; }
[[ -f $layout_path && ! -L $layout_path && $(head -1 "$layout_path") == SWITCHBLADE_WIDGETS_V1 ]]
[[ $(awk -F '\t' '$1=="SLOT" && $3=="1" && ++n<=3 {print $2}' "$layout_path") == $'plugin:dotfiles/apps\nplugin:dotfiles/review\nplugin:dotfiles/summary' ]]
print 'SWITCHBLADE_WIDGETS_V1\nSLOT\tplugin:dotfiles/todos\t1\nSLOT\tplugin:dotfiles/apps\t0' > "$HOME/layout"
cp "$HOME/layout" "$layout_path"
cp -R "$live" "$HOME/old"
cp "$receipt" "$HOME/expected"
apply
same
cmp "$HOME/layout" "$layout_path"
# Idempotent installs must still verify exact receipt bytes and file identity.
print >> "$receipt"
fail ok
cp "$HOME/expected" "$receipt"
mv "$live/plugin.wasm" "$HOME/module"
ln -s "$HOME/module" "$live/plugin.wasm"
fail ok
rm "$live/plugin.wasm"
mv "$HOME/module" "$live/plugin.wasm"
same
release two
print service > "$HOME/unit"
ln "$HOME/unit" "$HOME/link"
fail ok
rm "$HOME/link"
print custom >> "$HOME/unit"
fail ok
rm "$HOME/unit"
fail unit
[[ $(<"$HOME/unit") == personal ]]
rm "$HOME/unit"
same
for faultcase in check partial corrupt binary restart summary; do
  fail "$faultcase"
  same
done
: > "$HOME/log"
fail public
same
! grep -qx -- --apply "$HOME/log"
print stale > "$receipt"
fail ok
cmp "$live/plugin.wasm" "$HOME/old/plugin.wasm"
rm "$receipt"
fail ok
[[ ! -e $receipt ]]
cp "$HOME/expected" "$receipt"
ln "$receipt" "$HOME/link"
fail ok
rm "$HOME/link"
mv "$receipt" "$HOME/link"
ln -s "$HOME/link" "$receipt"
fail ok
rm "$receipt"
mv "$HOME/link" "$receipt"
for name in plugin.wasm switchblade.toml; do
  print custom >> "$live/$name"
  fail ok
  grep -aq custom "$live/$name"
  cp "$HOME/old/$name" "$live/$name"
done
fail race
grep -aq concurrent "$live/plugin.wasm"
cp "$HOME/old/plugin.wasm" "$live/"
mkdir "$HOME/other"
fail parent
[[ -L $live:h && -z $(ls -A "$HOME/other") ]]
rm "$live:h"
mv "$live:h.old" "$live:h"
same
fail publish
same
grep -qx personal "$state"/plugin-*/retired
fail lost
grep -q Recovery "$HOME/output"
backups=("$state"/plugin-*/previous(om))
cmp "$backups[1]" "$HOME/expected"
diff -r "$live" "$HOME/old"
[[ ! -e $receipt ]]
cp "$HOME/expected" "$receipt"
fail changed
[[ $(<"$receipt") == concurrent ]]
cp "$HOME/expected" "$receipt"
same
for faultcase in edit extra redirect; do
  fail "$faultcase"
  grep -q 'Rollback blocked' "$HOME/output"
  case $faultcase in
    edit) grep -aq concurrent "$live/plugin.wasm" ;;
    extra) [[ $(<"$live/extra") == personal ]] ;;
    redirect) [[ -L $live && -z $(ls -A "$HOME/other") ]] ;;
  esac
  mv "$live" "$HOME/$faultcase"
  cp -R "$HOME/old" "$live"
  same
done
apply
[[ $(<"$live/switchblade.toml") == two && $(<"$receipt") != $(<"$HOME/expected") ]]
cp "$receipt" "$HOME/expected"
apply
cmp "$HOME/layout" "$layout_path"
[[ ! -e "$HOME/native-env-leaked" && ! -e "$HOME/native-home-leaked" ]]
print 'plugin upgrade tests passed'
