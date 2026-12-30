# Reusable environment targets

OS profiles (`darwin`, `linux`, `omarchy`) still control workstation configuration.
Install targets are independent of those profiles:

| Target | Intended use | Installs |
|---|---|---|
| `desktop` | Personal macOS or Linux workstation | Existing bootstrap, profiles, Blood service and Switchblade plugin |
| `headless` | Linux x86-64 CLI VM / dev container | System development packages, SQLite, Blood 0.0.28 + twenty-one utilities, Thorn 0.3.12, Casket 0.1.0, headless planner / monitor CLI |
| `agent` | Cloud coding environment | Headless stack plus OpenCode 2.6.7, canonical AGENTS.md pointer and the anomaly-stack skill; fresh private System Map when installed at ~/dotfiles |

```bash
git clone https://github.com/jonkpub/dotfiles.git ~/dotfiles
cd ~/dotfiles
bash environments/setup.sh agent          # preview
bash environments/setup.sh agent --apply  # apply (headless, noninteractive)
export PATH="$HOME/.local/bin:$PATH"
bash environments/verify.sh agent
```

Use `headless` in place of `agent` for only CLI tools. Use `desktop` for the existing interactive bootstrap. The new headless targets require glibc Linux x86-64, a provisioned compiler environment, or an apt-based system with root or noninteractive sudo (dnf/pacman package paths are supported but not yet CI-verified), and outbound access to artifact and package repositories. Use `--skip-packages` when prerequisites are already present. The CLI target deliberately does not require nested namespaces to build tools; Casket execution itself still requires its runtime capabilities. ARM64 is not claimed: Thorn 0.3.12 has no pinned Linux ARM64 binary. Project-specific dependency versions (Rust, Python environments, Rune, etc.) remain the project's responsibility. No desktop or provider auth, key, service, shell-profile change, MCP auto-enrollment, or source-repository enrollment occurs. Existing regular files or foreign links are preserved. If the agent harness does not include `~/.local/bin` on PATH, export it in its terminal or project environment, not just in the install process.

## Adaptive provider setup

The agent target inspects the OS, architecture, glibc, package manager,
noninteractive package permissions, compiler prerequisites and installed agent
CLIs before installation. If the minimum build tools already exist it skips
system packages; otherwise it uses apt, dnf or pacman when available and
authorized. Unsupported hosts receive instructions, not incompatible downloads.
Installation still verifies the pinned tool versions and full tool suite.

```bash
python3 environments/agentctl.py detect
bash environments/setup.sh agent --apply --provider codex
# Or set ANOMALY_AGENT_PROVIDER=antigravity in the cloud setup environment.
```

A detected CLI is only a hint. An installed OpenCode binary does not prove
the current harness is OpenCode. Ambiguous or unconfirmed detection prints
the available provider guides, never writes provider-specific files.
With an explicit provider choice, setup can create a missing context bridge
for Codex, OpenCode or Antigravity; existing files and redirected directories
remain untouched. Cursor and unknown providers receive instructions for
their native setup. A conflict must be resolved by the agent without replacing
existing policy or credentials. Project-level environment files are not
automatically created. Confirm actual context loading and tool availability
in a fresh provider session; setup cannot prove that from a local executable.

## One portable `.agent` contract

The root [`.agent`](../.agent) file is the source of truth for cloud-agent
bootstrap. It contains the shared install command, not model settings, secrets,
provider permissions, or instructions. `AGENTS.md` remains the shared context.
The install command is identical for every harness. Do not assume each provider
natively discovers this filename: the small projection command below prints the
format it actually accepts and does not modify any provider settings.

```bash
python3 environments/agentctl.py install          # preview the contract
python3 environments/agentctl.py install --apply  # execute deliberately
python3 environments/agentctl.py render shell      # copy the setup command
```

| Harness | How to use the same contract |
|---|---|
| Grok Build / Cursor | Select `jonkpub/dotfiles` and enter `.agent` in the explicit config-as-code path picker. If the service rejects the custom filename, render `cursor` to a provider-owned config in the consuming project. No `.cursor` file is maintained in dotfiles. |
| Antigravity | Run `python3 environments/agentctl.py render antigravity` and use the JSON as the project's `.agents/environment.json`, or paste the `shell` projection in Project Settings → Environment → Setup script. |
| Codex / OpenAI | Paste `python3 environments/agentctl.py render codex` output, i.e. the printed shell command, into the environment's setup script. `AGENTS.md` is the context file; `.agent` is not auto-discovered. |
| OpenCode | Run the `opencode` projection as a shell setup command before starting OpenCode in the project. It uses the same underlying `AGENTS.md`. |
| Other CLI / CI | Run the `shell` projection, or explicitly invoke the local contract with `agentctl.py install --apply`. |

If a consuming project's setup already exists, integrate the printed command
rather than overwriting its existing fields or grants. For a cloud setup, use
the platform's actual install field and confirm the active build succeeds. The
script clones the public tool repository into a canonical `~/dotfiles` checkout,
installs the agent profile, and verifies the tools. No credentials or service
access is granted. `~/.local/bin` needs to be on the execution shell's PATH;
install-time exports alone do not persist. See [Grok Build configuration](https://docs.grok.com/build/agents-window/cloud-agent/configuration-in-code), [Antigravity Remote Agents](https://antigravity.google/docs/remote-agents/), [Codex Cloud](https://learn.chatgpt.com/docs/environments/cloud-environment), and [OpenCode instructions](https://opencode.ai/docs/instructions/).

Native binaries are built locally with verified pinned releases. Keep the checkout in place; links resolve to its cached tools. `dev-stack doctor --json` lists the installed tools; use the monitor's explicit enrollment command only for the project you want to watch. Run `workspace code` to launch OpenCode using the repo's CLI settings, and separately configure provider credentials. Direct `opencode` uses its normal configuration. Neither profile copies your personal machine map, secrets or private data.

### Blood release updates

The twice-daily release workflow discovers and verifies official stable Blood
release metadata, tests a migration against current dev, and opens a candidate
PR against dev only after Linux, clean-home, and macOS gates pass. A failed
migration leaves pins untouched. A candidate PR may require approval of its
own CI run; do not treat bot creation as a merge or stable promotion.
The actual promotion remains reviewed and explicit. Re-run normal setup to
adopt the promoted pin. On supported Linux/macOS, an exact known predecessor archive is verified
before an atomic compiler/skill directory exchange; the old directory remains
in a version-specific recovery slot rather than temporary staging. Unknown
predecessors and conflicting skill links are preserved. Native rollback of the
compiler bundle is separate from a full workstation/build rollback. Automatic live activation of a running workstation is held until the separate versioned whole-generation storage contract and recovery are validated; a release check never starts setup or interrupts a service.
The scheduler refreshes the local Blood context; new project guidance points
at the version-matched skill and native manifest. See docs/dev-stack.md.
The updater never writes credentials or changes provider configuration.
