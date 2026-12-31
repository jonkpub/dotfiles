# Dotfiles

Portable shell, Git, tmux and application settings for macOS, Linux and Omarchy. The base install works offline from a Git checkout. It needs Git, Zsh and Python 3.9+ with the standard library. It leaves package installation, compilation, services and sync to separate commands.

## Install configuration

```sh
git clone https://github.com/jonkpub/dotfiles.git "$HOME/dotfiles"
cd "$HOME/dotfiles"
bin/install-core
bin/install-core --apply
```

Start with the preview. `bash bootstrap.sh --preview` and `bash bootstrap.sh --apply` use the same installer. A profile mismatch, redirected parent, untracked source or conflicting link stops the install. `--keep-local` skips existing regular files. Existing global Git settings are always preserved. A failed apply rolls back links created by that run.

| Profile | Configuration |
| --- | --- |
| [macOS](profiles/darwin/) and [Linux](profiles/linux/) | Zsh startup files, POSIX login profile, Starship and the common settings |
| [Omarchy](profiles/omarchy/) | Bash workflow fragment and common settings. Keeps `.bashrc`, the login shell, Hyprland and stock Starship intact. |
| [Common](profiles/common/) | Git include, tmux, Atuin, broot and `AGENTS.md` |

The installer detects the host. Use `--profile darwin`, `--profile linux` or `--profile omarchy` to require a match. Package lists are references only. Edit tracked files here and put local overrides in `~/.config/dotfiles/local/`. Keep credentials and personal Git identity out of the checkout.

On a fresh home, `~/.gitconfig` is a writable wrapper. For an existing Git configuration, first check `git config --global --get-all include.path`. Review and back up your file before adding `~/.config/dotfiles/git/portable.gitconfig` as an include. No existing Git configuration is edited automatically.

**Undo:** keep the preview and apply output. Remove only the links created by that run after checking each `readlink` result against the printed absolute source. Preserve `.gitconfig` and any later local edits; remove only the intended include after review. Keep the checkout in place while links point to it.

## Optional tools

Each tool has an independent repository, install guide and release history. This checkout records reviewed revisions in [tools.lock](tools.lock). There are no submodules.

| Command to preview | What `--apply` adds |
| --- | --- |
| `bin/tools workstation` | [Workstation](https://github.com/jonkpub/workstation): builds the terminal CLI and links `workspace`, `dev-stack` and local context helpers. |
| `bin/tools workstation-switchblade` | [Switchblade extension](https://github.com/jonkpub/workstation-switchblade): builds an unpaired template against the latest stable SDK. |
| `bin/tools blood-toolchain` | [Blood toolchain](https://github.com/jonkpub/blood-toolchain): builds the compiler reporter and links its commands. Utilities are a separate `bin/install --tools --apply` in that checkout. |

Add `--apply` only after review. Add `--checkout-only` to fetch without running an installer. `--verify` checks an existing checkout without network access. The destination is `~/Projects/personal/NAME`. Different origins, revisions and local edits are left for manual review. Use `export PATH="$HOME/.local/bin:$PATH"` in an existing terminal after linking commands.

The managed resident service and extension are disabled. Use local workstation commands. The Switchblade build produces a static offline template for review only. For a private system map, preview `refresh-system-map --check` before `refresh-system-map --apply`. To use an alternate profile checkout, pass its canonical absolute path as `DOTFILES_SOURCE_DIR`.

## Moving from an embedded installation

A checkout running the previous service may also supply shell and helper links. Do not switch that checkout in place. Retain the original revision, ignored build directories, user units and private state. Verify the independent tools in a separate home first. Inspect links individually. Before stopping an old service, quit its launcher and disable or privately quarantine the legacy Dotfiles extension. Review the rollback plan first. Retire credentials separately. No migration script deletes installed software, moves user files or disables system tools.

## Verification and providers

```sh
zsh tests/install-core-test.zsh
bash tests/tools-test.bash
python3 -m unittest discover -s environments
```

Tests use disposable homes and require `rg`. See [environment targets](environments/README.md) for the explicit Linux `headless` and `agent` profiles and provider setup. The [workstation policy](config/workstation/) remains local configuration.
