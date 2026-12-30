#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
cd "${0:A:h:h}"
source bin/switchblade-release.zsh
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
metadata="$scratch/latest"
switchblade_metadata() {
  [[ "$1" == anomalyco/switchblade && "$2" == latest ]] || return 1
  print -r -- "$fixture"
}
curl() {
  [[ "$argv[-3]" == https://github.com/anomalyco/switchblade/releases/download/v9.8.7/example ]] || return 1
  print -rn -- "$payload" > "$argv[-1]"
}
fixture='{"tag_name":"v9.8.7","assets":[{"name":"example","digest":"sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"}]}'
tag=$(switchblade_latest "$metadata")
[[ "$tag" == v9.8.7 ]]
payload=abc
switchblade_download anomalyco/switchblade "$tag" example "$metadata" "$scratch/out"
[[ "$(<"$scratch/out")" == abc ]]
payload=tampered
if switchblade_download anomalyco/switchblade "$tag" example "$metadata" "$scratch/out" 2>/dev/null; then exit 1; fi
for fixture in '{"tag_name":"v9.8.7","draft":true}' '{"tag_name":"v9.8.7","prerelease":true}' '{"tag_name":"main"}' ''; do
  if switchblade_latest "$metadata" >/dev/null 2>&1; then exit 1; fi
done
mkdir -p "$scratch"/{tools,scripts,src/updater}
writer="$scratch/scripts/write-build-info.sh"
fixture="$scratch/src/updater/updater_tests.blood"
for style in shell blood; do
  target=$writer
  if [[ $style == blood ]]; then
    print 'blood run tools/write_build_info.blood' > "$writer"
    target="$scratch/tools/write_build_info.blood"
  fi
  print 'priv const SWITCHBLADE_LINUX_TARGET: str = "linux-x64"\nother = "linux-x64"' > "$target"
  print 'payload linux-x64 and linux-x64' > "$fixture"
  switchblade_arm_target "$scratch"
  grep -q 'SWITCHBLADE_LINUX_TARGET.*linux-arm64' "$target"
  grep -q 'other = "linux-x64"' "$target"
  [[ $(<"$fixture") == 'payload linux-arm64 and linux-arm64' ]]
done
print 'unrecognized generator' > "$writer"
print 'payload linux-x64' > "$fixture"
if switchblade_arm_target "$scratch"; then exit 1; fi
[[ $(<"$fixture") == 'payload linux-x64' ]]
print 'Switchblade release, Linux target and checksum checks passed'
