#!/bin/zsh -f
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
repo=${0:A:h:h}
tmp=$(mktemp -d "$repo/.routing-test.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
export HOME="$tmp/home" SWITCHBLADE_HOME="$tmp/home/isolated"
unset SWITCHBLADE_CONTROL_SOCK
cfg="$SWITCHBLADE_HOME/config"
pack="$cfg/extensions/dotfiles"
file="$cfg/overrides.tsv"
mkdir -p "$pack"
cp "$repo/integrations/switchblade/switchblade.toml" "$pack/"
printf '\000asm\001\000\000\000' > "$pack/plugin.wasm"
printf '# switchblade-overrides v2\n# keep me\nP\tcmd:keep_awake\t0\nA\tother\tcmd:search_files\nW\t1\n' > "$tmp/base"
route() { "$repo/bin/workspace" routing "$@" }
reject() {
  if "$@" >/dev/null 2>&1; then print -u2 "unexpected success: $*"; exit 1; fi
}
args=(screenshots=shots power=awake files=find reveal=show)
reject route $args
cp "$tmp/base" "$file"
preview=$(route $args)
token=${preview##*DIGEST }
[[ ${#token} == 64 ]]
cmp "$tmp/base" "$file"
apply=(--apply "$token" --quit-confirmed)
undo=(--rollback "$token" --quit-confirmed)
reject route $args --apply "$token"
reject route power=awake $apply
reject route power=awake files=awake
reject route power=other
reject route power=UPPER
reject route power=abcdefghijklmnopq
reject route keep_awake=test
reject route $args $undo
touch "$SWITCHBLADE_HOME/control.sock"
reject route $args $apply
rm "$SWITCHBLADE_HOME/control.sock"
for bad in $'A\t AWake \tcmd:keep_awake' $'A\told\text:dotfiles/files' \
           $'XE\text:dotfiles' $'XE\text:dotfiles/reveal' $'X\text:dotfiles/power' \
           $'A\tbroken' '# switchblade-overrides v1' $'\xff' ; do
  cat "$tmp/base" > "$file"
  print -r -- "$bad" >> "$file"
  reject route $args
done
cat "$tmp/base" > "$file"
print '# changed' >> "$file"
reject route $args $apply
cat "$tmp/base" > "$file"
ln "$file" "$tmp/linked"
reject route $args
rm "$tmp/linked"
mv "$file" "$tmp/real"
ln -s "$tmp/real" "$file"
reject route $args
mv -f "$tmp/real" "$file"
ln -s "$SWITCHBLADE_HOME" "$HOME/link"
SWITCHBLADE_HOME="$HOME/link" reject route $args
SWITCHBLADE_HOME="$HOME/../home/isolated" reject route $args
HOME=/ reject route $args
HOME=relative reject route $args
cmp "$tmp/base" "$file"
cache="$SWITCHBLADE_HOME/cache"
lock="$cache/locks/overrides.tsv.lock"
[[ ! -e $cache ]]
ln -s "$tmp" "$cache"
reject route $args $apply
[[ ! -e $tmp/locks ]]
rm "$cache"
route $args $apply
[[ -f $lock ]]
contended() {
  python3 -I - "$lock" "$repo/bin/workspace" routing "$@" <<'PY'
import fcntl, os, stat, subprocess, sys
with open(sys.argv[1], 'r+b') as f:
    assert stat.S_IMODE(os.fstat(f.fileno()).st_mode) == 0o600
    fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
    result = subprocess.run(sys.argv[2:], capture_output=True, timeout=20)
    assert result.returncode and b"settings locked" in result.stderr, result
    assert os.path.samefile(f.fileno(), sys.argv[1])
PY
}
contended $args $undo
cp "$file" "$tmp/applied"
for pair in $args; do
  grep -Fxq $'A\t'"${pair#*=}"$'\text:dotfiles/'"${pair%=*}" "$file"
done
reject route $args $apply
sed 's/keep me/changed/' "$tmp/applied" > "$file"
reject route $args $undo
cat "$tmp/applied" > "$file"
route $args $undo
cmp "$tmp/base" "$file"
contended $args $apply
mv "$lock" "$tmp/saved-lock"
ln -s "$tmp/saved-lock" "$lock"
reject route $args $apply
rm "$lock"
ln "$tmp/saved-lock" "$lock"
reject route $args $apply
rm "$lock"
mv "$tmp/saved-lock" "$lock"
chmod 666 "$lock"
reject route $args $apply
chmod 600 "$lock"
cmp "$tmp/base" "$file"
for cmd in apps review status todos health toolchain; do
  home_preview=$(route --pin "$cmd")
  home_digest=${home_preview##*DIGEST }
  route --pin "$cmd" --apply "$home_digest" --quit-confirmed >/dev/null
  grep -Fq $'P\t'"ext:dotfiles/$cmd"$'\t' "$file"
  route --pin "$cmd" --rollback "$home_digest" --quit-confirmed >/dev/null
  cmp "$file" "$tmp/base"
  route "$cmd=panel" >/dev/null
  reject route --pin "$cmd" --hide-builtins
done
reject route --pin filenames
# Pins coexist with aliases and personal shortcuts. Hiding is separately reviewed.
pins=(--pin screenshots files power)
reject route --hide-builtins screenshots=shots
reject route --pin screenshots=shots
reject route --pin reveal
reject route --pin files files
if [[ $OSTYPE == darwin* ]]; then
  reject route $pins --hide-builtins
else
  reject route --pin power screenshots --hide-builtins
fi
cat "$tmp/base" > "$tmp/personal"
printf 'P\tcmd:clipboard\nA\tshots\text:dotfiles/screenshots\nH\tcmd:keep_awake\t13\t35\t✦P\n' >> "$tmp/personal"
cp "$tmp/personal" "$file"
preview=$(route $pins)
pin_token=${preview##*DIGEST }
[[ ${#pin_token} == 64 ]]
cmp "$tmp/personal" "$file"
reject route $pins --apply "$pin_token"
route $pins --apply "$pin_token" --quit-confirmed
printf 'P\text:dotfiles/screenshots\t2\nP\text:dotfiles/files\t3\nP\text:dotfiles/power\t4\n' > "$tmp/pins"
cat "$tmp/personal" "$tmp/pins" | cmp - "$file"
reject route $pins
# A native save can normalize older pins. Never edit a changed snapshot.
awk -F '\t' '$1=="P" && NF==2 {print $0 "\t" ++i; next} {print}' "$file" > "$tmp/resaved"
cp "$tmp/resaved" "$file"
if route $pins --rollback "$pin_token" --quit-confirmed 2>"$tmp/error"; then exit 1; fi
grep -q 'manually in Switchblade' "$tmp/error"
reject route $pins
cmp "$tmp/resaved" "$file"
cat "$tmp/personal" "$tmp/pins" > "$file"
route $pins --rollback "$pin_token" --quit-confirmed
cmp "$tmp/personal" "$file"
printf '# switchblade-overrides v2\nP\tcmd:clipboard\t0\nA\tshots\text:dotfiles/screenshots\nH\tcmd:clipboard\t3\t9\t⌘⇧V\nK\topt+space\n' > "$tmp/clean"
for bad in $'P\tcmd:search_files\t1' $'P\text:dotfiles/files\t1' \
           $'P\tcmd:other\t' $'P\tcmd:other\t-1' $'P\tcmd:other\t 1' \
           $'P\tcmd:other\t18446744073709551616' $'P\tcmd:other\t1\t2' \
           $'P\t\t0' $'P\tcmd:other\tabc' $'P\tcmd:search_files' $'A\tfind\tcmd:search_files' \
           $'H\tcmd:search_files\t13\t1\t✦S' $'X\tcmd:search_files' \
           $'XE\text:dotfiles' $'X\text:dotfiles/files' $'XE\text:dotfiles/power' \
           $'P\text:dotfiles/screenshots' $'H\tbroken'; do
  cp "$tmp/clean" "$file"
  print -r -- "$bad" >> "$file"
  reject route $pins --hide-builtins
done
cp "$tmp/clean" "$file"
preview=$(route $pins)
plain=${preview##*DIGEST }
preview=$(route $pins --hide-builtins)
hide=${preview##*DIGEST }
[[ ${#hide} == 64 && $plain != $hide ]]
cmp "$tmp/clean" "$file"
reject route $pins --hide-builtins --apply "$plain" --quit-confirmed
route $pins --hide-builtins --apply "$hide" --quit-confirmed
cat "$tmp/clean" > "$tmp/hidden"
printf 'P\text:dotfiles/screenshots\t1\nP\text:dotfiles/files\t2\nP\text:dotfiles/power\t3\n' >> "$tmp/hidden"
if [[ $OSTYPE == darwin* ]]; then
  printf 'X\tcmd:search_screenshots\nX\tcmd:search_files\nX\tcmd:keep_awake\n' >> "$tmp/hidden"
else
  printf 'X\tcmd:search_files\n' >> "$tmp/hidden"
fi
cmp "$tmp/hidden" "$file"
reject route $pins --rollback "$hide" --quit-confirmed
sed 's/opt+space/cmd+space/' "$tmp/hidden" > "$file"
reject route $pins --hide-builtins --rollback "$hide" --quit-confirmed
cp "$tmp/hidden" "$file"
route $pins --hide-builtins --rollback "$hide" --quit-confirmed
cmp "$tmp/clean" "$file"
# Moving the three home widgets is opt-in. Rollback also restores a disabled
# System card and removes any slots introduced by this particular operation.
widget_path="$cfg/widgets.tsv"
reject route
reject route --pin
reject route --home
printf 'SWITCHBLADE_WIDGETS_V1\nPRICE\tETH\nSLOT\tplugin:dotfiles/summary\t0\nSLOT\ttimer\t0\nSLOT\tplugin:other/test\t1\nSLOT\tplugin:dotfiles/review\t1\nSLOT\tplugin:dotfiles/todos\t0\n' > "$tmp/layout"
cp "$tmp/layout" "$widget_path"
reject route --home --hide-builtins
reject route --home --pin
reject route --home $args
for bad in $'SLOT\tplugin:dotfiles/summary\t1' $'SLOT\tplugin:dotfiles/apps\t2' 'SWITCHBLADE_WIDGETS_V2' $'SLOT\t plugin:dotfiles/apps\t1' ; do
  cp "$tmp/layout" "$widget_path"
  print -r -- "$bad" >> "$widget_path"
  reject route --home
done
cp "$tmp/layout" "$widget_path"
preview=$(route --home)
home_digest=${preview##*DIGEST }
[[ $home_digest == *.0.51.20 ]]
cmp "$tmp/layout" "$widget_path"
reject route --home --apply "$home_digest"
reject route --home --rollback "$home_digest" --quit-confirmed
reject route --home $apply
touch "$SWITCHBLADE_HOME/control.sock"
reject route --home --apply "$home_digest" --quit-confirmed
rm "$SWITCHBLADE_HOME/control.sock"
print '# changed' >> "$widget_path"
reject route --home --apply "$home_digest" --quit-confirmed
cp "$tmp/layout" "$widget_path"
route --home --apply "$home_digest" --quit-confirmed
reject route --home
printf 'SWITCHBLADE_WIDGETS_V1\nSLOT\tplugin:dotfiles/apps\t1\nSLOT\tplugin:dotfiles/review\t1\nSLOT\tplugin:dotfiles/summary\t1\n' > "$tmp/new-layout"
grep -vE '^(SWITCHBLADE|SLOT[[:space:]]plugin:dotfiles/(review|summary))' "$tmp/layout" >> "$tmp/new-layout"
cmp "$tmp/new-layout" "$widget_path"
lock="$cache/locks/widgets.tsv.lock"
contended --home --rollback "$home_digest" --quit-confirmed
reject route --home --rollback "$home_digest.0" --quit-confirmed
print '# edited' >> "$widget_path"
reject route --home --rollback "$home_digest" --quit-confirmed
cp "$tmp/new-layout" "$widget_path"
route --home --rollback "$home_digest" --quit-confirmed
cmp "$tmp/layout" "$widget_path"
cmp "$tmp/clean" "$file"
cp "$tmp/base" "$file"
mkdir -p "$HOME/.local/share/switchblade/config"
cp "$tmp/base" "$HOME/.local/share/switchblade/config/overrides.tsv"
cp -R "$cfg/extensions" "$HOME/.local/share/switchblade/config/"
SWITCHBLADE_HOME="$HOME/.local/share/switchblade" reject route $args
mkdir "$HOME/.config"
mv "$cfg" "$HOME/.config/switchblade"
preview=$(SWITCHBLADE_HOME='' route $args)
[[ ! -e $HOME/.cache ]]
default_token=${preview##*DIGEST }
SWITCHBLADE_HOME='' route $args --apply "$default_token" --quit-confirmed
lock="$HOME/.cache/switchblade/locks/overrides.tsv.lock"
SWITCHBLADE_HOME='' contended $args --rollback "$default_token" --quit-confirmed
SWITCHBLADE_HOME='' route $args --rollback "$default_token" --quit-confirmed
SWITCHBLADE_HOME='' reject route $args $apply
cmp "$tmp/base" "$HOME/.config/switchblade/overrides.tsv"
# Optional real host codec check. Re-serialize a disposable copy, with no running host.
if [[ -n ${1:-} ]]; then
  host=${1:A}
  (
    cd "$tmp"
    mkdir -p codec/config
    cp applied codec/config/overrides.tsv
    env -i PATH=/usr/bin:/bin HOME="$HOME" SWITCHBLADE_HOME="$tmp/codec" \
      SWITCHBLADE_CONTROL_SOCK=./unused.sock "$host" ctl config set appearance dark
    for pair in $args; do
      grep -Fxq $'A\t'"${pair#*=}"$'\text:dotfiles/'"${pair%=*}" codec/config/overrides.tsv
    done
    grep -Fxq $'P\tcmd:keep_awake\t0' codec/config/overrides.tsv
    [[ -f codec/cache/locks/overrides.tsv.lock ]]
    ! cmp -s applied codec/config/overrides.tsv || exit 1
  )
fi
print 'routing tests passed'
