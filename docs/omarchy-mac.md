# Running the workstation on a Mac with Omarchy

## Choose the right environment

- **Apple Silicon, native install.** Check the [Omarchy Mac support table](https://omarchy.org/manual/mac-support/) for the exact model. Back up first and connect power. Use Omarchy's Mac installer from macOS and follow its Recovery instructions. The installer resizes the macOS partition for a side-by-side install. Do not use the generic ARM image as a bare-metal Mac installer.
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

Start in the Linux checkout after building the core. Each fresh build resolves
the [latest stable Switchblade release](https://github.com/anomalyco/switchblade/releases/latest),
checks out its tag, uses the SDK's Blood toolchain and verifies the matching
ARM64 wgpu-native archive against GitHub's digest. Changed release metadata
or missing checksums stop the build. Run the build as your regular user.

```bash
cd ~/dotfiles
sudo pacman -S --needed git curl perl zsh python clang lld pkgconf unzip wayland wayland-protocols libxkbcommon libxcb freetype2 harfbuzz fontconfig cairo libpng vulkan-icd-loader noto-fonts
bin/build-switchblade --linux-arm64
```

Use the Vulkan driver for the installed GPU. The live guest used software
Vulkan (`vulkan-swrast`). To run the SDK's Linux release tests as part of the
build, use this command **instead** of the last line above:

```bash
SWITCHBLADE_RUN_TESTS=batch bin/build-switchblade --linux-arm64
```

This runs up to eight test files per invocation. Use a persistent build
volume with room for compiler caches and temporary objects. A live ISO
can store both in RAM. The 8 GiB test VM ran out of memory in three
groups. We verified those files separately: one group in two batches of
four and two groups after freeing the VM's disposable compiler cache.
If the build exits early, give the guest more memory and rerun it.
The build adjusts the SDK target and updater fixtures for `linux-arm64`,
removes display variables for clipboard tests and selects Noto Sans for
font metrics. It leaves the upstream signature-checking tests enabled.

The outputs are `.build/switchblade-linux-arm64`, an unpaired extension
template and `.build/switchblade-sdk`. Verify the executable and install it
only if the active path is free. Save the old binary privately before any
upgrade. This example uses an exclusive hard link on one filesystem.

```bash
(
  set -eu
  export PATH="$HOME/.local/bin:$PATH"
  mkdir -p "$HOME/.local/bin"
  .build/switchblade-linux-arm64 --version
  ln -T .build/switchblade-linux-arm64 "$HOME/.local/bin/switchblade"
  bin/workspace switchblade --preview
  bin/workspace switchblade --apply
  bin/workspace switchblade --start
  bin/workspace switchblade --show
)
```

Use `workspace switchblade --show` in a reviewed Hyprland binding. Direct
launch or the upstream login item can start an independent Home scan. The
[managed launcher](dev-stack.md#managed-launcher) starts hidden with an
empty native file index. Complete onboarding and look for **Dotfiles Power**.
Run `bin/workspace dashboard` from another terminal. To remove only the
manual hard link, quit the launcher, check that `~/.local/bin/switchblade`
and `.build/switchblade-linux-arm64` are the same inode with
`test "$HOME/.local/bin/switchblade" -ef .build/switchblade-linux-arm64`,
and unlink only the active name. If either changed,
inspect both before proceeding.

## Reuse the verified build

The last verified launcher was **v0.1.19**, upstream commit
`2c2b99507e9f2e746a9eefec31c98e16cee9368f`, built with Blood 0.0.27,
Clang 19.1.7 and wgpu-native v29.0.1.1 in an Omarchy 4.6.3 ARM64 live VM.
This is an unsigned local-channel build. It includes the launcher,
notices, installer and README. It contains no paired module or service key.
It requires ARM64 Linux, glibc 2.43 or newer and the graphical libraries
listed in the archive README. The ELF load segments have 64 KiB alignment.
Check `getconf GNU_LIBC_VERSION` and `getconf PAGESIZE`. Rebuild locally
if libraries differ and repeat the hardware checks on a native installation.

From an **empty directory**, use an authenticated GitHub CLI with access to
the [repository's draft releases](https://github.com/jonkpub/dotfiles/releases).
Drafts require write access. This example selects the draft matching the
current stable upstream tag. If it is unavailable, build from source.

```bash
(
  set -eu
  tag=$(gh api repos/anomalyco/switchblade/releases/latest --jq .tag_name)
  [[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
  name="switchblade-${tag#v}-linux-arm64.tar.gz"
  release="switchblade-$tag-linux-arm64"
  gh release download "$release" --repo jonkpub/dotfiles -p "$name" -p "$name.sha256"
  digest=$(gh release view "$release" --repo jonkpub/dotfiles --json assets \
    --jq ".assets[] | select(.name == \"$name\") | .digest")
  test "sha256:$(sha256sum "$name" | cut -d' ' -f1)" = "$digest"
  sha256sum -c "$name.sha256"
  tar -xzf "$name"
  bash install.sh --check
)
```

Read `README.md` and `install.sh` in the extracted directory. After review:

```bash
(
  set -eu
  export PATH="$HOME/.local/bin:$PATH"
  bash install.sh --apply
  cd ~/dotfiles
  bin/build-switchblade
  bin/workspace switchblade --preview
  bin/workspace switchblade --apply
  bin/workspace switchblade --start
  bin/workspace switchblade --show
)
```

The launcher and extension SDK must match. If a new stable tag appeared
between steps, use a fresh matching build. To undo an **archive install**,
quit the launcher and run `bash install.sh --rollback` from the unpacked
directory. This removes only the verified active link and keeps the versioned
executable for reactivation with `--apply`. The installer refuses replacements,
changed bytes, unsafe permissions and unexpected hard links. It does not
change shortcuts, settings, the extension or the Blood service.

## Compiler and hardware checks

The live image needed Zsh, Clang and LLD. Bootstrap requests these through
pacman. The verified guest set `CC` and `BLOOD_CC` to the same Clang
19.1.7 executable. If you need to select another compatible Clang, export
both variables before the build. Use Omarchy's normal update process.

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
~/.local/bin/workspace health --dependencies
~/.local/bin/workspace switchblade --start
~/.local/bin/workspace dashboard
~/.local/bin/workspace workspaces --text
~/.local/bin/workspace files --text
~/.local/bin/workspace power --text
~/.local/bin/workspace search status
```

Look for `Omarchy` in the summary and `hyprctl` with the active desktop under
Workspaces. Open [Widgets](dev-stack.md#dashboard-and-widgets) to arrange the
three cards. If the service cannot see the compositor, run these commands from
the active desktop and retry.

```bash
systemctl --user import-environment HYPRLAND_INSTANCE_SIGNATURE WAYLAND_DISPLAY XDG_CURRENT_DESKTOP
systemctl --user restart org.jonkpub.workspace
journalctl --user -u org.jonkpub.workspace -n 30 --no-pager
```

Linux uses systemd sleep inhibition. Display-only and lid behavior must be
checked on physical hardware. Indexing is opt-in. A live ISO can report
different device IDs for a directory and its files. The catalog skips
files across that boundary. Test with a disposable folder on a single
filesystem and verify the file count before relying on search. Install
Poppler and Tesseract with English data for optional document search.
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
