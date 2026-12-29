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
print 'Switchblade release and checksum checks passed'
