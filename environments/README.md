# Reusable environment targets

OS profiles (`darwin`, `linux`, `omarchy`) still control workstation configuration.
Install targets are independent of those profiles:

| Target | Intended use | Installs |
|---|---|---|
| `desktop` | Personal macOS or Linux workstation | Existing bootstrap, profiles, native dashboard and integrations picker |
| `headless` | Linux x86-64 CLI VM / dev container | System development packages, Node 24.22.3, Blood 0.0.20 + eleven utilities, Thorn 0.3.12, Casket 0.1.0, locked PsychoScript 0.21.0 and headless planner / monitor CLI |
| `agent` | Cloud coding environment | Headless stack plus OpenCode 2.6.7, canonical AGENTS.md pointer and the anomaly-stack skill; fresh private System Map when installed at ~/dotfiles |

```bash
git clone https://github.com/jonkpub/dotfiles.git ~/dotfiles
cd ~/dotfiles
bash environments/setup.sh agent          # preview
bash environments/setup.sh agent --apply  # apply (headless, noninteractive)
export PATH="$HOME/.local/bin:$PATH"
bash environments/verify.sh agent
```

Use `headless` in place of `agent` for only CLI tools. Use `desktop` for the existing interactive bootstrap. The new headless targets require glibc Linux x86-64, an apt-based system with root or noninteractive sudo, and outbound access to artifact and package repositories. Use `--skip-packages` when prerequisites are already present. The CLI target deliberately does not require nested namespaces to build tools; Casket execution itself still requires its runtime capabilities. ARM64 is not claimed: Thorn 0.3.12 has no pinned Linux ARM64 binary. Project-specific dependency versions (Rust, Python environments, Rune, etc.) remain the project's responsibility. No desktop or provider auth, key, service, shell-profile change, MCP auto-enrollment, or source-repository enrollment occurs. Existing regular files or foreign links are preserved. If the agent harness does not include `~/.local/bin` on PATH, export it in its terminal or project environment, not just in the install process.

## Cloud agent config as code

In the environment setup picker, select `jonkpub/dotfiles` and enter `.cursor/environment.json` (default branch), then save. This config clones the public tools to a canonical `~/dotfiles` checkout independent of which project repository launches first, runs the agent target, and verifies the commands. It does not grant any additional repository/MCP permissions. Add project-specific install tasks and secrets separately as appropriate. A saved environment must actually select this repo/file; check the active Build succeeds. A failed Build can retain an earlier environment. See [Grok Build configuration](https://docs.grok.com/build/agents-window/cloud-agent/configuration-in-code).

Native binaries are built locally with verified pinned releases. Keep the checkout in place; links resolve to its cached tools. `dev-stack doctor --json` lists the installed tools; use the monitor's explicit enrollment command only for the project you want to watch. Run `workspace code` to launch OpenCode using the repo's CLI settings, and separately configure provider credentials. Direct `opencode` uses its normal configuration. Neither profile copies your personal machine map, secrets or private data.
