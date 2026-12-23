# macOS profile

The public macOS profile contains only portable command-line tooling.

The optional `Brewfile.anomaly` uses the official Anomaly tap for Blood
utilities and standalone Casket. Preview with `bin/dev-stack provision`.
See the [development stack guide](../../docs/dev-stack.md) for installation.

Keep macOS application choices, other Homebrew taps, personal package lists, agent
providers, and machine-specific paths in untracked local overrides. The common
shell profile intentionally does not assume `/opt/homebrew`, `~/Library/pnpm`,
or any model-provider path.
