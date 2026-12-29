#!/usr/bin/env bash
# Run as the workstation owner. Only the system package manager gets sudo.
set -euo pipefail

die() { printf 'workspace: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

system_packages() {
  local p
  local missing=()
  if [[ $os == Darwin ]]; then
    if ! xcode-select -p >/dev/null 2>&1; then
      echo 'Choose Install in the Apple Command Line Tools dialog. Waiting for the compiler…'
      xcode-select --install
      until xcode-select -p >/dev/null 2>&1; do sleep 5; done
    fi
    return
  fi
  if have apt-get; then
    for p in git curl ca-certificates zsh python3 perl tar gzip unzip build-essential libwayland-client0 libxkbcommon0 \
      libxcb1 libxcb-randr0 libfontconfig1 libfreetype6 libharfbuzz0b libvulkan1; do
      [[ $(dpkg-query -W -f='${db:Status-Status}' "$p" 2>/dev/null || :) == installed ]] || missing+=("$p")
    done
    if (( ${#missing[@]} )); then
      sudo apt-get update
      sudo apt-get install -y --no-install-recommends "${missing[@]}"
    fi
  elif have pacman; then
    sudo pacman -S --needed --noconfirm git curl ca-certificates zsh python perl tar gzip unzip \
      base-devel wayland libxkbcommon libxcb fontconfig freetype2 harfbuzz vulkan-icd-loader
  elif have dnf; then
    sudo dnf install -y git curl ca-certificates zsh python3 perl-Digest-SHA tar gzip unzip gcc gcc-c++ make \
      wayland-libs libxkbcommon libxcb fontconfig freetype harfbuzz vulkan-loader
  else
    die 'Supported Linux package managers are apt, pacman and dnf.'
  fi
}

# Downloads are never piped to an interpreter. Unpack only after digest verification.
fetch() {
  local url=$1 sha=$2
  curl -fLsS --retry 3 --proto '=https' --proto-redir '=https' "$url" -o "$tmp/archive"
  (cd "$tmp" && printf '%s  archive\n' "$sha" | shasum -a 256 -c -)
}

runtime() {
  local store=$root/.build/runtime
  [[ ! -L "$root/.build" && ! -L "$store" ]] || die 'Refusing a redirected build directory.'
  mkdir -p "$store"
  tmp=$(mktemp -d "$store/.setup.XXXXXXXX")
  trap 'rm -rf -- "$tmp"' EXIT
  [[ ! -L "$store/blood" ]] || die 'Refusing redirected Blood runtime.'
  export PATH="$store/node/bin:$store/blood:$store/thorn:$PATH"
  if ! have node || ! have npm || ! node -e 'process.exit(+process.versions.node.split(".")[0]<24?1:0)'; then
    echo 'Installing a workspace-local Node and npm'
    [[ ! -e "$store/node" ]] || die 'Check the existing local Node installation.'
    fetch "https://nodejs.org/dist/v24.22.3/node-v24.22.3-$node_platform.tar.gz" "$node_sha"
    mkdir "$tmp/node"
    tar -xzf "$tmp/archive" --strip-components=1 -C "$tmp/node"
    mv "$tmp/node" "$store/node"
  fi
  if [[ $(blood --version 2>/dev/null || :) != 'blood 0.0.26 '* ]]; then
    echo 'Installing workspace-local Blood 0.0.26'
    [[ ! -L "$store/blood" && ( ! -e "$store/blood" || -d "$store/blood" ) ]] || die 'Check the existing local Blood installation.'
    local archive="blood-0.0.26-$blood_platform.tar.gz"
    fetch "https://github.com/anomalyco/blood/releases/download/v0.0.26/$archive" \
      "$(awk -v name="$archive" '$2==name {print $1}' "$root/core/SHA256SUMS")"
    mkdir "$tmp/blood"
    tar -xzf "$tmp/archive" -C "$tmp/blood"
    [[ $("$tmp/blood/blood" --version) == 'blood 0.0.26 '* ]] || die 'Blood archive version mismatch'
    if [[ -d "$store/blood" ]]; then mv "$store/blood" "$(mktemp -d "$store/blood.previous.XXXXXXXX")/blood"; fi
    mv "$tmp/blood" "$store/blood"
  fi
  if [[ $(thorn --version 2>/dev/null || :) != 'thorn 0.3.12' ]]; then
    echo 'Installing workspace-local Thorn 0.3.12'
    [[ ! -e "$store/thorn" ]] || die 'Check the existing local Thorn installation.'
    fetch "https://github.com/anomalyco/thorn/releases/download/v0.3.12/thorn-$thorn_platform" "$thorn_sha"
    mkdir "$tmp/thorn"
    chmod 755 "$tmp/archive"
    mv "$tmp/archive" "$tmp/thorn/thorn"
    mv "$tmp/thorn" "$store/thorn"
  fi
  hash -r
  node --version
  blood --version
  thorn --version
}

checkout() {
  local repo=https://github.com/jonkpub/dotfiles.git
  if [[ -e "$root" || -L "$root" ]]; then
    [[ ! -L "$root" && -d "$root/.git" && -x "$root/bin/workspace" ]] ||
      die "Refusing to replace $root. Set DOTFILES_DIR to a new location."
    [[ $(git -C "$root" remote get-url origin) == "$repo" ]] || die 'Existing checkout has a different origin.'
    echo "Using $root without pulling over local work."
  else
    git clone --branch main "$repo" "$root"
    # BUNDLED_REVISION
  fi
}

main() {
  local os root node_platform thorn_platform blood_platform node_sha thorn_sha
  os=$(uname -s)
  root=${DOTFILES_DIR:-"$HOME/dotfiles"}
  [[ "$root" == /* && "$root" != / ]] || die 'Use an absolute checkout path.'
  case "$os-$(uname -m)" in
    Linux-x86_64)
      node_platform=linux-x64; thorn_platform=linux-x64; blood_platform=linux-x86_64
      node_sha=061ec3e3062115705b56b51fa9cc330ab50d34b6969387d4e4b1a50c6809acc2
      thorn_sha=1e649a819ae299f69cac0bd3bbdff0af6b02d38dd8f34481c8883407724870cd ;;
    Darwin-arm64)
      node_platform=darwin-arm64; thorn_platform=macos-arm64; blood_platform=macos-arm64
      node_sha=ff6e17d4874b76d272212b908cc020d6e815fba5a6c7eaaa06add725840307fd
      thorn_sha=03de4861c4f32b79ceeeac8524303d6755239d5f72dffec9ebf2c7c8c6d25d16 ;;
    *) die 'This build supports x86-64 Linux and Apple Silicon macOS.' ;;
  esac
  if [[ ${1:-} == --local ]]; then root=$(cd "$(dirname "$0")" && pwd -P); fi
  echo "Install build prerequisites, set up $root and open Integrations."
  echo 'Existing regular files are preserved. Optional tools and scheduling start unselected.'
  if [[ ${1:-} == --preview ]]; then return; fi
  [[ $# == 0 || ( $# == 1 && "$1" == --local ) ]] || die 'Usage: bash bootstrap.sh [--preview|--local]'
  (( EUID != 0 )) || die 'Run as your normal user, without sudo.'
  if [[ $os == Darwin ]]; then
    (( $(sw_vers -productVersion | cut -d. -f1) >= 26 )) || die 'Thorn requires macOS 26 or newer.'
  fi
  system_packages
  if [[ ${1:-} != --local ]]; then checkout; fi
  [[ -x "$root/bin/workspace" ]] || die 'This revision does not contain the workspace installer.'
  runtime
  "$root/bin/workspace" setup --apply --first-run
  "$root/bin/workspace" integrations
}
main "$@"
