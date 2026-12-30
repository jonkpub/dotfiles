#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
cd "${0:A:h:h}"
scratch=$(mktemp -d)
trap 'rm -r -- "$scratch" </dev/null' EXIT
export HOME=${scratch:A} PATH="$scratch:$PATH"
cat >"$scratch/uname" <<'SH'
#!/bin/sh
case "$1" in
  -s) echo Linux ;;
  -m) echo "$TEST_ARCH" ;;
  -sm) echo "Linux $TEST_ARCH" ;;
  *) exit 2 ;;
esac
SH
chmod +x "$scratch/uname"
for arch in aarch64 arm64; do
  plan=$(TEST_ARCH=$arch bash bootstrap.sh --preview)
  [[ $plan == *'ARM64 Linux uses the terminal'* && $plan == *'systemd user service'* ]]
done
[[ $(TEST_ARCH=x86_64 bash bootstrap.sh --preview) == *'Install Switchblade'* ]]
[[ ! -e "$HOME/dotfiles" ]]
print 'Linux bootstrap architecture previews passed'

# Exercise the desktop package lists without access to real package managers.
sed -n '/^system_packages() {/,/^}/p' bootstrap.sh > "$scratch/packages.sh"
for manager in apt-get pacman dnf; do
  packages=$(bash -eu -s -- "$scratch/packages.sh" "$manager" <<'SH'
source "$1"
manager=$2
os=Linux blood_platform=linux-x86_64
PATH=/nonexistent
have() { [[ $1 == "$manager" ]]; }
dpkg-query() { [[ $3 != python3 ]] && printf installed; }
sudo() { printf '%s\n' "$@"; }
system_packages
SH
  )
  package=python3
  if [[ $manager == pacman ]]; then package=python; fi
  grep -Fxq -- "$package" <<< "$packages" || { print -u2 "Missing $package for $manager"; exit 1; }
done

# A manual checkout must fail before building or installing anything.
mkdir -p "$scratch/checkout/bin"
cp bin/{workspace,workspace-switchblade} "$scratch/checkout/bin/"
for tool in git sqlite3 perl curl; do ln -s "$scratch/uname" "$scratch/$tool"; done
for entry in workspace workspace-switchblade; do
  args=(--apply)
  if [[ $entry == workspace ]]; then args=(setup --host --no-sync --switchblade --apply); fi
  if TEST_ARCH=x86_64 PATH="$scratch" "$scratch/checkout/bin/$entry" "${args[@]}" >"$scratch/check" 2>&1; then exit 1; fi
  grep -Fq 'Missing python3' "$scratch/check"
  [[ ! -e "$scratch/checkout/.build" && ! -e "$HOME/.local" ]]
done
print 'Desktop Python prerequisites passed'
