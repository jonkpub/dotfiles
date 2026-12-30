#!/usr/bin/env bash
# Hosted Apple Silicon compatibility gate, not a workstation installer.
set -euo pipefail
[[ $(uname -sm) == 'Darwin arm64' ]] || exit 1
(( $(sw_vers -productVersion | cut -d. -f1) >= 26 )) || exit 1
expected=${1:?expected Blood version required}
[[ $expected =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
cd "$root"
work=$(mktemp -d)
# Thorn deliberately seals its store read-only. Only unseal the isolated
# scratch directory we created, never a user's installed store.
cleanup(){
  local rc=$?
  trap - EXIT
  chmod -R u+rwX "$work" && rm -rf -- "$work" || { echo 'scratch cleanup failed' >&2; (( rc != 0 )) || rc=1; }
  exit "$rc"
}
trap cleanup EXIT
export HOME="$work/home"
mkdir "$HOME"
export XDG_CACHE_HOME="$HOME/.cache" XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share" XDG_STATE_HOME="$HOME/.local/state"
fetch(){
  curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 "$1" -o "$work/$3"
  (cd "$work" && printf '%s  %s\n' "$2" "$3" | shasum -a 256 -c -)
}
fetch https://github.com/anomalyco/thorn/releases/download/v0.3.12/thorn-macos-arm64 03de4861c4f32b79ceeeac8524303d6755239d5f72dffec9ebf2c7c8c6d25d16 thorn
fetch https://github.com/anomalyco/casket/releases/download/v0.1.0/casket-0.1.0-macos-arm64.tar.gz 2cfd08071230621bafa378ed1acb76ba3ab447e278b018d27a03c17b3376507a casket.tar.gz
tar -xzf "$work/casket.tar.gz" -C "$work"
chmod 755 "$work/thorn" "$work/casket"
export PATH="$work:$PATH"
[[ $(thorn --version) == 'thorn 0.3.12' ]] || exit 1
[[ $(casket --version) == 'casket 0.1.0' ]] || exit 1
xcode-select -p
sqlite3 --version
python3 -m unittest discover -s environments -p test_blood_runtime.py
python3 -m unittest discover -s environments -p test_switchblade_native_env.py
# Check the release pin with the verified compiler, then run actual Thorn
# recipes using the same candidate checkout, not a different host toolchain.
bin/with-blood --fetch bash -euo pipefail -c '
  [[ $(blood --version) == "blood $1 "* ]] || exit 1
  bin/build-stack core
  bin/build-blood-tools --stack
  export PATH="$PWD/.build/blood-bin:$PATH"
  [[ $(cat .build/blood-bin/.blood-version) == "$1" ]] || exit 1
  for tool in blood-tools bgrep bfd bdu bjq bawk bdiff bsort bcsv btoml bpm; do "$tool" --version; done
  [[ $(printf "x\ny\n" | bgrep -n "^y$") == "2:y" ]] || exit 1
  [[ $(printf "{\"v\":[2,3]}\n" | bjq -r ".v | add") == 5 ]] || exit 1
  bash environments/verify-blood-cli.sh
' _ "$expected"
