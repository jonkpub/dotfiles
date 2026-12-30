#!/usr/bin/env bash
# Run as the workstation owner. Only the system package manager gets sudo.
set -euo pipefail

die() { printf 'workspace: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

system_packages() {
  local p
  local missing=()
  if [[ $os == Darwin ]]; then
    local receipt=/Library/Apple/System/Library/Receipts/com.apple.pkg.CLTools_Executables.bom
    if ! xcode-select -p >/dev/null 2>&1; then
      echo 'Choose Install in the Apple Command Line Tools dialog. Waiting for the compiler…'
      xcode-select --install
      until xcode-select -p >/dev/null 2>&1; do sleep 5; done
    elif [[ ! -e "$receipt" && ! -e /var/db/receipts/com.apple.pkg.CLTools_Executables.bom ]]; then
      echo 'Apple Command Line Tools are present without an installer receipt; setup will use the host Blood build instead of Thorn.'
      echo 'To restore Thorn builds, allow Apple Software Update hosts and reinstall with xcode-select --install or Software Update.'
    fi
    if ! have wasm-ld && ! compgen -G "$root/.build/runtime/rustup/toolchains/stable-*/lib/rustlib/*/bin/gcc-ld/wasm-ld" >/dev/null; then
      have brew || die 'Install LLVM LLD (wasm-ld) before setup.'
      brew install lld
    fi
    return
  fi
  if [[ $blood_platform == linux-arm64 ]]; then
    have pacman || die 'Linux ARM64 bootstrap currently requires pacman. See docs/omarchy-mac.md.'
    sudo pacman -S --needed git sqlite fd xdg-utils wl-clipboard curl ca-certificates zsh perl tar gzip base-devel clang lld pkgconf glib2
    return
  fi
  if have apt-get; then
    for p in git sqlite3 fd-find xdg-utils wl-clipboard xclip curl ca-certificates zsh python3 perl tar gzip unzip build-essential lld libwayland-client0 libxkbcommon0 \
      libxcb1 libxcb-randr0 libfontconfig1 libfreetype6 libharfbuzz0b libvulkan1 pkg-config libglib2.0-dev libglib2.0-bin; do
      [[ $(dpkg-query -W -f='${db:Status-Status}' "$p" 2>/dev/null || :) == installed ]] || missing+=("$p")
    done
    if (( ${#missing[@]} )); then
      sudo apt-get update
      sudo apt-get install -y --no-install-recommends "${missing[@]}"
    fi
  elif have pacman; then
    sudo pacman -S --needed --noconfirm git sqlite fd xdg-utils wl-clipboard xclip curl ca-certificates zsh python perl tar gzip unzip \
      base-devel lld wayland libxkbcommon libxcb fontconfig freetype2 harfbuzz vulkan-icd-loader pkgconf glib2
  elif have dnf; then
    sudo dnf install -y git sqlite fd-find xdg-utils wl-clipboard xclip perl-Unicode-Normalize perl-JSON-PP curl ca-certificates zsh python3 perl-Digest-SHA tar gzip unzip gcc gcc-c++ make lld \
      wayland-libs libxkbcommon libxcb fontconfig freetype harfbuzz vulkan-loader pkgconf-pkg-config glib2-devel
  else
    die 'Supported Linux package managers are apt, pacman and dnf.'
  fi
}

# Downloads are never piped to an interpreter. Unpack only after digest verification.
fetch() {
  local url=$1 sha=$2
  curl -fLsS --retry 3 --proto '=https' --proto-redir '=https' "$url" -o "$tmp/archive"
  if have sha256sum; then
    (cd "$tmp" && printf '%s  archive\n' "$sha" | sha256sum -c -)
  else
    (cd "$tmp" && printf '%s  archive\n' "$sha" | shasum -a 256 -c -)
  fi
}

runtime() {
  local store=$root/.build/runtime
  [[ ! -L "$root/.build" && ! -L "$store" ]] || die 'Refusing a redirected build directory.'
  mkdir -p "$store"
  tmp=$(mktemp -d "$store/.setup.XXXXXXXX")
  trap 'rm -rf -- "$tmp"' EXIT
  export PATH="$store/blood:$store/thorn:$PATH"
  # Only replace the prior managed release if every existing file matches the
  # verified official archive; unknown files and all links remain untouched.
  if [[ $(blood --version 2>/dev/null || :) != 'blood 0.0.28 '* ]]; then
    echo 'Installing workspace-local Blood 0.0.28'
    [[ ! -L "$store/blood" ]] || die 'Refusing redirected Blood installation.'
    if [[ -e "$store/blood" ]]; then
      [[ -d "$store/blood" && -x "$store/blood/blood" && ! -L "$store/blood/blood" ]] || die 'Check the existing local Blood installation.'
      previous=$("$store/blood/blood" --version | awk '{print $2}')
      [[ "$previous" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die 'Unrecognized Blood version; preserving it.'
      old_sha=$(awk -v name="blood-$previous-$blood_platform.tar.gz" '$2==name {print $1}' "$root/core/BLOOD_HISTORY_SHA256SUMS")
      [[ "$old_sha" =~ ^[0-9a-f]{64}$ ]] || die 'No recognized previous Blood version for this platform.'
      python3 - "$previous" 0.0.28 <<'PYTHON'
import sys
assert tuple(map(int,sys.argv[1].split("."))) < tuple(map(int,sys.argv[2].split("."))), "refuse downgrade"
PYTHON
      fetch "https://github.com/anomalyco/blood/releases/download/v$previous/blood-$previous-$blood_platform.tar.gz" "$old_sha"
      mkdir "$tmp/old-reference"
      tar -xzf "$tmp/archive" -C "$tmp/old-reference"
      [[ -z $(find "$store/blood" -type l -print -quit) ]] && diff -qr "$store/blood" "$tmp/old-reference" >/dev/null || die 'Local Blood differs from the verified previous release; preserving it.'
    fi
    local archive="blood-0.0.28-$blood_platform.tar.gz"
    fetch "https://github.com/anomalyco/blood/releases/download/v0.0.28/$archive" \
      "$(awk -v name="$archive" '$2==name {print $1}' "$root/core/SHA256SUMS")"
    mkdir "$tmp/blood"
    tar -xzf "$tmp/archive" -C "$tmp/blood"
    [[ $("$tmp/blood/blood" --version 2>/dev/null || :) == 'blood 0.0.28 '* ]] || die 'Verified archive has an unexpected Blood version.'
    if [[ -d "$store/blood" ]]; then
      # No rename gap and no rollback data inside the exit-trap staging path.
      [[ ! -L "$store/blood" && -z $(find "$store/blood" -type l -print -quit) ]] && diff -qr "$store/blood" "$tmp/old-reference" >/dev/null || die 'Local Blood changed during upgrade.'
      python3 -I "$root/environments/blood_runtime.py" "$store/blood" "$tmp/blood" "$previous" 0.0.28 || die 'Compiler activation held; previous generation preserved.'
    else
      [[ ! -e "$store/blood" && ! -L "$store/blood" ]] || die 'Blood destination changed during setup.'
      mv "$tmp/blood" "$store/blood"
    fi
  fi
  if [[ $blood_platform == linux-arm64 ]]; then
    hash -r
    blood --version
    return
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
  local os root thorn_platform blood_platform thorn_sha
  os=$(uname -s)
  root=${DOTFILES_DIR:-"$HOME/dotfiles"}
  [[ "$root" == /* && "$root" != / ]] || die 'Use an absolute checkout path.'
  case "$os-$(uname -m)" in
    Linux-aarch64|Linux-arm64) blood_platform=linux-arm64 ;;
    Linux-x86_64)
      thorn_platform=linux-x64; blood_platform=linux-x86_64
      thorn_sha=1e649a819ae299f69cac0bd3bbdff0af6b02d38dd8f34481c8883407724870cd ;;
    Darwin-arm64)
      thorn_platform=macos-arm64; blood_platform=macos-arm64
      thorn_sha=03de4861c4f32b79ceeeac8524303d6755239d5f72dffec9ebf2c7c8c6d25d16 ;;
    *) die 'This build supports x86-64 Linux, ARM64 Omarchy and Apple Silicon macOS.' ;;
  esac
  if [[ ${1:-} == --local ]]; then root=$(cd "$(dirname "$0")" && pwd -P); fi
  if [[ $blood_platform == linux-arm64 ]]; then
    echo "Install pacman prerequisites, build Blood in $root and enable the systemd user service. ARM64 Linux uses the terminal without Thorn or Switchblade."
  else
    echo "Install build prerequisites, set up $root and open Integrations. Install Switchblade and enable the local Blood service."
  fi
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
  [[ ! -L "$root/.build" && ! -L "$root/.build/runtime" ]] || die 'Refusing redirected build directory.'
  mkdir -p "$root/.build/runtime"
  if [[ "${WORKSTATION_BLOOD_SETUP_LOCK:-}" != "$root/.build/runtime" ]] || ! python3 -I "$root/environments/blood_runtime.py" --verify-setup-lock "$root/.build/runtime" "${WORKSTATION_BLOOD_SETUP_LOCK_FD:-}" >/dev/null 2>&1; then
    exec python3 -I "$root/environments/blood_runtime.py" --setup-lock "$root/.build/runtime" "$root/bootstrap.sh" --local
  fi
  runtime
  if [[ $blood_platform == linux-arm64 ]]; then
    "$root/bin/workspace" setup --apply --first-run --host --no-switchblade
    "$root/bin/workspace" service --apply
    echo 'Ready. Run ~/.local/bin/workspace workspaces --text inside Hyprland.'
  else
    "$root/bin/workspace" setup --apply --first-run
    "$root/bin/workspace" integrations
  fi
}
main "$@"
