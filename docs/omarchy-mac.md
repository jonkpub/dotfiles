# Running the workstation on a Mac with Omarchy

## Choose the right environment

- **Apple Silicon, native install.** Check the [Omarchy Mac support table](https://omarchy.org/manual/mac-support/) for the exact model. M1 Pro MacBook Pro is listed. Back up first and connect power. Use Omarchy's Mac installer from macOS and follow its Recovery instructions. The installer resizes the macOS partition for a side-by-side install. Do not use the generic ARM image as a bare-metal Mac installer.
- **Apple Silicon, VM.** Follow the same manual's Try Omarchy link. Use a persistent guest if you want settings to survive a reboot. A live ISO session loses changes when powered off.
- **Intel Mac.** Consult the same manual for model and T2 requirements. Once booted into x86-64 Omarchy, the standard Linux setup can install the latest stable Switchblade host.
- **Already running Omarchy?** Skip the OS installation entirely.

## Inside Omarchy

Open a terminal in your Hyprland session as your normal user. Keep the Linux
checkout in the guest's or Linux installation's own home directory. Do not
reuse macOS build outputs, service keys or plugin pairings across systems.

```bash
uname -sm
omarchy-version
cd ~/dotfiles
bash bootstrap.sh --preview
bash bootstrap.sh --local
```

Use a Git checkout containing this revision. The published branch may lag local changes. The bootstrap checks its own
architecture. On `Linux aarch64` or `Linux arm64` with pacman, it requests
build prerequisites including Zsh, Clang and LLD, verifies the pinned Linux
ARM64 Blood compiler, builds on the host, links the Omarchy profile and
enables the systemd user service. The profile preserves the existing Bash
setup. On a new shell, use `~/.local/bin/workspace` if it is not on PATH.

The ARM bootstrap skips Thorn and installs the command-line backend first.
Keep Omarchy's launcher and shortcuts while checking the optional UI.

## Build Switchblade on ARM64 Linux

Run from the updated Linux checkout. Every fresh build resolves the
[latest stable Switchblade release](https://github.com/anomalyco/switchblade/releases/latest),
checks its Git tag, uses that SDK's verified Blood compiler and selects the
matching ARM64 wgpu-native archive from the SDK's Linux release workflow.
Downloads require GitHub access. A missing digest or changed workflow stops the
build. The helper builds the launcher and the unpaired plugin together.

```bash
cd ~/dotfiles
sudo pacman -S --needed git curl perl zsh clang lld pkgconf unzip wayland wayland-protocols libxkbcommon libxcb freetype2 harfbuzz fontconfig cairo libpng vulkan-icd-loader noto-fonts
bin/build-switchblade --linux-arm64
```

Use the Vulkan driver for your hardware. The VM used Vulkan software rendering
with `vulkan-swrast`. The full upstream suite exhausted the 8 GiB VM
when run in one process. To include it in a fresh build, use 32-file batches.

```bash
SWITCHBLADE_RUN_TESTS=batch bin/build-switchblade --linux-arm64
```

The helper adjusts the SDK's Linux target and its updater test manifests
for ARM64. Signature checks remain enabled in the relevant tests. The
build runs without display variables so clipboard failure tests cannot write
to a live desktop clipboard. A temporary Fontconfig file selects Noto Sans
for the upstream font metrics test. The VM default, Liberation Sans, gives
regular and bold W the same width. Desktop font preferences stay unchanged.

For a new installation, run the following block. It stops if a launcher
already exists. For an upgrade, quit the existing launcher and back it up
before repeating the block.

```bash
(
  set -e
  export PATH="$HOME/.local/bin:$PATH"
  mkdir -p "$HOME/.local/bin"
  .build/switchblade-linux-arm64 --version
  ln -T .build/switchblade-linux-arm64 "$HOME/.local/bin/switchblade"
  bin/workspace switchblade --apply
  switchblade --doctor
)
```

Launch `~/.local/bin/switchblade` in Hyprland, finish onboarding and search
for **Dotfiles Power**. Check `bin/workspace dashboard` in a second terminal.
If desired, bind `switchblade --show` using Hyprland after checking the
launcher is on the compositor's PATH.

## Reuse the verified build

Last verified Switchblade build was **v0.1.6** in the ARM64 live VM. Reuse is
optional. Sign into GitHub with write access to the dotfiles repository and
open [Releases](https://github.com/jonkpub/dotfiles/releases). Download the
Linux ARM64 draft archive and its matching SHA-256 file into an empty directory.
Alternatively, in an empty directory, use an authenticated GitHub CLI to
fetch the newest saved build matching the current upstream stable release.
If no matching draft exists, use the fresh build above.

```bash
tag=$(gh api repos/anomalyco/switchblade/releases/latest --jq .tag_name) &&
gh release download "switchblade-$tag-linux-arm64" --repo jonkpub/dotfiles
```

Check the archive digest against GitHub's asset details. From that directory run

```bash
(
  set -e
  sha256sum -c switchblade-*-linux-arm64.tar.gz.sha256
  tar -xzf switchblade-*-linux-arm64.tar.gz
  bash install.sh
  cd ~/dotfiles
  bin/workspace switchblade --apply
  ~/.local/bin/switchblade --doctor
)
```

The archive only supplies the launcher. Pairing builds the plugin if needed
and keeps the key local to this login. If the upstream release has advanced,
prefer a fresh build to keep the launcher and plugin SDK together. Check
`getconf GNU_LIBC_VERSION` and `getconf PAGESIZE`. The archived executable
requires glibc 2.43 or later and has 64 KiB ELF segment alignment. For a
different page size or library mismatch, rebuild locally and repeat the checks.
A successful VM run does not establish compatibility with the Mac's native GPU.

## Compiler and hardware checks

The live image needed Zsh, Clang and LLD. Bootstrap requests these through
pacman. Blood warned about loop vectorization in Clang 23.1.5 during the VM
build. Prefer Clang 23.1.8 or later, or set `BLOOD_CC` to another compatible
Clang 16+ executable before setup. Use Omarchy's normal update process.

The test VM used 4 KiB pages. Check `getconf PAGESIZE` on a native installation.
If it differs, rerun `bin/build-core` with the pinned compiler on PATH and
exercise the tests before assuming the same results. From the checkout after
bootstrap, run the following in Bash.

```bash
export PATH="$PWD/.build/runtime/blood:$PATH"
bin/build-core
for suite in panels fileops power search search-documents search-watch parity; do
  zsh "tests/$suite-test.zsh" || break
done
```

## Verify after setup

```bash
~/.local/bin/workspace service --status
~/.local/bin/workspace dashboard
~/.local/bin/workspace workspaces --text
~/.local/bin/workspace files --text
~/.local/bin/workspace power --text
~/.local/bin/workspace search status
```

Look for `omarchy` in the summary and `hyprctl` with the active desktop under
Workspaces. If the service cannot see the compositor, run these commands from
the active desktop and retry.

```bash
systemctl --user import-environment HYPRLAND_INSTANCE_SIGNATURE WAYLAND_DISPLAY XDG_CURRENT_DESKTOP
systemctl --user restart org.jonkpub.workspace
journalctl --user -u org.jonkpub.workspace -n 30 --no-pager
```

Linux uses systemd sleep inhibition. Display-only and lid behavior must be
checked on physical hardware. Indexing is opt-in. Install Poppler and Tesseract
with English data through Omarchy's package manager for optional document search.
See [desktop commands](dev-stack.md#desktop-panels) and [test coverage](desktop-parity.md).

## Manual ARM64 setup without upstream sync

If the prerequisites are already installed, use these commands instead of
bootstrap. Run from the repository root, with a network connection for the
verified compiler download if Blood 0.0.26 is absent.

```bash
bin/workspace setup --host --no-switchblade --no-sync
bin/workspace setup --host --no-switchblade --no-sync --apply
bin/workspace service --apply
```

To unregister the matching service, run `bin/workspace service --remove`.
This leaves the checkout, profile links and personal data in place.
