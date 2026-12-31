# Environment targets

The OS profile selects configuration. The environment target selects the
installation scope. All commands below preview until `--apply` is supplied.

| Target | Scope |
| --- | --- |
| `desktop` | Offline [configuration only](../README.md#install-configuration). |
| `headless` | On glibc Linux x86-64, provisions the [pinned](../tools.lock) Blood toolchain, 21 utilities, Thorn, Casket and the workstation CLI. |
| `agent` | Headless tools, OpenCode, missing shared context links, matching compiler skill, private local reports and an optional provider bridge. Requires `~/dotfiles`. |

```bash
cd ~/dotfiles
bash environments/setup.sh agent
bash environments/setup.sh agent --apply
export PATH="$HOME/.local/bin:$PATH"
bash environments/verify.sh agent
```

The Linux profiles require Git, Bash, Python 3.11+ and network access. Tool
checkouts go under `~/Projects/personal`. The toolchain may request packages
through apt, dnf or pacman with root or approved noninteractive sudo. Pass
`--skip-packages` when the prerequisites are available. ARM64 Linux uses
the independent host installers; the full Thorn profile targets x86-64.
These profiles leave the shell, desktop service, sync, project enrollment and
provider authentication alone. Keep checkouts in place while commands point at
them. Verify the exact commits with `bin/tools NAME --verify` before use.

For rollback, inspect `readlink` on each user command or context link, and use
the matching [workstation](https://github.com/jonkpub/workstation#install-the-cli)
or [toolchain](https://github.com/jonkpub/blood-toolchain#provision-a-linux-build-environment)
recovery instructions. Preserve local files, previous compiler generations and
private reports. Rebuild disposable cloud environments from a reviewed earlier
revision rather than editing a running environment.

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
script clones the public configuration repository into a canonical `~/dotfiles` checkout,
installs the agent profile, and verifies the tools. No credentials or service
access is granted. `~/.local/bin` needs to be on the execution shell's PATH;
install-time exports alone do not persist. See [Grok Build configuration](https://docs.grok.com/build/agents-window/cloud-agent/configuration-in-code), [Antigravity Remote Agents](https://antigravity.google/docs/remote-agents/), [Codex Cloud](https://learn.chatgpt.com/docs/environments/cloud-environment), and [OpenCode instructions](https://opencode.ai/docs/instructions/).

Native tools are built from the reviewed repositories. `dev-stack doctor --json` lists the installed tools; use the monitor's explicit enrollment command only for the project you want to watch. Run `workspace code` to launch OpenCode using the repo's CLI settings, and separately configure provider credentials. Direct `opencode` uses its normal configuration. Neither profile copies your personal machine map, secrets or private data.
