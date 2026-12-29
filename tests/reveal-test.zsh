#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
root=${0:A:h:h}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/XXXXXX")
export HOME=${tmp:A} PATH="${tmp:A}:$PATH"
unset SWITCHBLADE_CONTROL_SOCK
cleanup() {
  if [[ -s $tmp/pid ]]; then kill "$(<"$tmp/pid")" 2>/dev/null || :; fi
  chmod 700 "$HOME/Projects/sub" || :
  rm -r -- "$tmp" </dev/null
}
trap cleanup EXIT
panel() { "$root/bin/workspace" reveal --text "$@"; }
deny() { if "$@" >/dev/null 2>&1; then print -u2 'Expected denial'; exit 1; fi; }
token() { print -rn -- "$1" | od -An -tx1 | tr -d ' \n'; }
mkdir -p "$HOME/Projects/sub" "$HOME/Downloads"
name="Café 'one' [2].md"
rel=Projects/sub/$name
file=$HOME/$rel
print 'No automatic preview' > "$file"
touch "$HOME/Projects/sub/.hidden" "$HOME/Projects/key.pem" "$HOME/Downloads/ok"
ln -s "$HOME/Downloads" "$HOME/Projects/alias"
p=$(panel "$file")
[[ $p == Files$'\t'Projects/sub$'\n'"browse-0-$(token "$rel")"$'\t'"$name"$'\t'"$rel"$'\tSelected\t'* ]]
[[ $p != *'No automatic preview'* && $p != *'.hidden'* ]]
[[ $(panel --items Projects/sub) == Files$'\tProjects\n'*$'\tSelected\tBrowse this folder\tgo'* ]]
[[ $(panel --folders "$HOME/Projects/sub/") == Files$'\tProjects/sub\n'* ]]
[[ $(panel "$file" "$file" Downloads/ok) == 'Reveal'$'\t2 selected locations\n'* ]]
[[ $(panel "$root/core/main.blood") == Files$'\tdotfiles/core\n'* ]]
deny panel --folders "$file"
for bad in /etc/passwd "$HOME" 'Projects/alias/ok' 'Projects/../Downloads/ok' \
  'Projects//sub' 'Projects/key.pem' 'Projects/sub/.hidden' "$HOME-x/Projects" \
  'file://elsewhere/Projects' $'Projects/\n' '' 'Projects/deleted'; do
  deny panel "$file" "$bad"
done
ln "$file" "$HOME/Downloads/hard"
deny panel "$file"
unlink "$HOME/Downloads/hard"
chmod 000 "$HOME/Projects/sub"
deny panel "$file"
chmod 700 "$HOME/Projects/sub"
many=()
repeat 17; do many+=("$file"); done
deny panel "${many[@]}"
"$root/bin/workspace" feature files off >/dev/null
deny panel "$file"
"$root/bin/workspace" feature files on >/dev/null

# Neither file paths nor secrets can reach the launcher's control search.
source "$root/tests/fixtures/prepare-launcher.zsh"
launcher_fixture "$root"
fixture=$HOME/dotfiles
cat > "$HOME/curl" <<'SH'
#!/bin/sh
set -eu
case "$*" in
  '-q --noproxy * --max-time 2 --silent --fail --config - -X POST'|\
  '-q --noproxy * --max-time 2 --silent --fail --config - -X GET') ;;
  *) touch "$HOME/leaked"; exit 1 ;;
esac
read -r url
read -r key
test "$key" = "header = \"X-Workspace-Key: $(cat "$HOME/.local/share/workstation/service/key")\""
case "$url" in
  */reveal/*) echo queued ;;
  */receipt/*) test -f "$HOME/invoked"; echo "${ANSWER:-received}" ;;
  */withdraw/*) touch "$HOME/withdrawn"; echo cleared ;;
  *) exit 1 ;;
esac
SH
chmod 700 "$HOME"/{switchblade,curl}
key=$HOME/.local/share/workstation/service/key
chmod 644 "$key"
deny "$fixture/bin/workspace" reveal "$file"
deny "$root/bin/workspace-query" status
[[ ! -e $HOME/invoked && ! -e $HOME/withdrawn && ! -e $HOME/leaked ]]
chmod 600 "$key"
"$fixture/bin/workspace" reveal --items "$file"
[[ $(<"$HOME/invoked") == ext:dotfiles/reveal && -f $HOME/withdrawn && ! -e $HOME/leaked ]]
unlink "$HOME/withdrawn"
export ANSWER=rejected
deny "$fixture/bin/workspace" reveal "$file"
[[ -f $HOME/withdrawn && ! -e $HOME/leaked ]]
print 'External Reveal validation, batching, launcher privacy and cleanup passed'
