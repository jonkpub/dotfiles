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
