#!/usr/bin/env python3
"""Inspect capabilities; bridge only missing, known context files on explicit apply."""
import argparse
import json
import os
import platform
import shutil
import subprocess
from pathlib import Path

PROVIDERS = ('cursor', 'opencode', 'codex', 'antigravity')
COMMANDS = {
    'cursor': ('cursor', 'cursor-agent', 'grok', 'grok-build'),
    'opencode': ('opencode',),
    'codex': ('codex',),
    'antigravity': ('agy', 'antigravity', 'gemini'),
}
GUIDANCE = {
    'cursor': 'Use the explicit repo config picker with .agent, or render cursor into your project-owned .cursor/environment.json if required. Read the project AGENTS.md and the shared home AGENTS.md. Verify the active Build.',
    'opencode': 'Use the installed CLI. A missing ~/.config/opencode/AGENTS.md can link to the shared context. Preserve project and provider config, then run opencode --version and start in the project.',
    'codex': 'Use the rendered setup shell command in the environment setup field. A missing ~/.codex/AGENTS.md can link to the shared context. Ensure the runtime shell sees ~/.local/bin and reads project AGENTS.md.',
    'antigravity': 'Use /env-setup, the project setup script, or render antigravity into the project-owned .agents/environment.json. A missing ~/.gemini/GEMINI.md can import home AGENTS.md; restart the agent and verify its project context.',
}
TOOLS = ('git', 'curl', 'bash', 'zsh', 'shasum', 'tar', 'clang', 'cc', 'python3', 'sqlite3', 'blood', 'thorn', 'casket', 'opencode')


def inspect(which=shutil.which, system=None, machine=None, glibc=None, uid=None, sudo_ok=None):
    system = platform.system() if system is None else system
    machine = platform.machine() if machine is None else machine
    glibc = platform.libc_ver()[0] == 'glibc' if glibc is None else glibc
    uid = os.geteuid() if uid is None else uid
    available = {tool: bool(which(tool)) for tool in TOOLS}
    candidates = [p for p, cmds in COMMANDS.items() if any(which(cmd) for cmd in cmds)]
    # Deliberately do not treat secrets, arbitrary env values, or an installed
    # client as proof of which harness is orchestrating the session.
    missing = [t for t in ('git','curl','bash','zsh','shasum','tar','clang','cc','python3','sqlite3') if not available[t]]
    if sudo_ok is None:
        sudo_ok = False
        if uid != 0 and which('sudo') and missing:
            try:
                sudo_ok = subprocess.run(['sudo','-n','true'], stdout=subprocess.DEVNULL,
                                         stderr=subprocess.DEVNULL, timeout=5).returncode == 0
            except (OSError, subprocess.TimeoutExpired):
                pass
    managers = [p for p in ('apt-get','dnf','pacman','brew') if which(p)]
    supported = system == 'Linux' and machine in ('x86_64','AMD64') and glibc
    package_mode = 'skip' if not missing else (next((m for m in managers if m in ('apt-get','dnf','pacman')), 'manual') if (uid == 0 or sudo_ok) else 'manual')
    return dict(os=system, architecture=machine, glibc=glibc,
                supported_headless=supported, tools=available, candidates=candidates,
                package_managers=managers, missing=missing, package_mode=package_mode)


def select(report, requested):
    if requested != 'auto':
        return requested, 'explicit'
    candidates = report['candidates']
    return (candidates[0], 'unconfirmed installed-client hint') if len(candidates) == 1 else ('unknown', 'ambiguous or unavailable')


def safe_dir(root, directory):
    """No symlinks or non-directory ancestors beneath the canonical home."""
    relative = directory.relative_to(root)
    cur = root
    for comp in relative.parts:
        cur = cur / comp
        if cur.is_symlink() or (cur.exists() and not cur.is_dir()):
            return False
        cur.mkdir(exist_ok=True)
    return True


def bridge(home, provider):
    source = home / 'AGENTS.md'
    if not source.is_file():
        return 'shared AGENTS.md missing; read ~/dotfiles/AGENTS.md and configure context manually'
    if provider not in ('codex','opencode','antigravity'):
        return 'no provider-owned context file created; follow native instructions'
    path = {'codex': home/'.codex/AGENTS.md',
            'opencode': home/'.config/opencode/AGENTS.md',
            'antigravity': home/'.gemini/GEMINI.md'}[provider]
    if not safe_dir(home, path.parent):
        return 'provider context directory redirected or unavailable; configure manually'
    if path.is_symlink() or path.exists():
        return 'existing provider context preserved; verify it imports the shared context'
    try:
        if provider == 'antigravity':
            with path.open('x') as f:
                f.write('<!-- managed-by: dotfiles-provider-context-v1 -->\n@~/AGENTS.md\n')
        else:
            path.symlink_to(source)
    except (FileExistsError, PermissionError):
        return 'provider context unchanged; configure manually'
    return 'missing provider context bridged; confirm provider loaded it in a new session'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('detect','guide','bridge'))
    parser.add_argument('--provider', choices=('auto', 'unknown', *PROVIDERS), default='auto')
    parser.add_argument('--json', action='store_true')
    args = parser.parse_args()
    report = inspect()
    provider, confidence = select(report, args.provider)
    report.update(provider=provider, detection=confidence)
    if args.action == 'bridge':
        # Auto detection is advisory. Explicitly selected provider only.
        home = Path.home()
        if home.is_symlink() or home.resolve() != home or home == Path('/'):
            raise SystemExit('unsafe HOME')
        report['context_result'] = bridge(home, provider) if confidence == 'explicit' and provider != 'unknown' else 'automatic provider guess does not authorize provider-specific writes'
    if args.json:
        print(json.dumps(report, indent=2))
        return
    if args.action == 'detect':
        print(json.dumps(report, indent=2))
        return
    print('Provider:', provider, '(' + confidence + ')')
    print('Host:', report['os'], report['architecture'], '| prerequisites:', report['package_mode'])
    if report['missing']:
        print('Missing prerequisites:', ', '.join(report['missing']))
    if not report['supported_headless']:
        print('Full headless profile unsupported on this host; select a compatible Linux x64/glibc image or use project-specific tools. Do not install incompatible binaries or claim success.')
    if report['package_mode'] == 'manual':
        print('Install missing prerequisites in the provider setup image or request approved package access. Retry with --skip-packages only once they exist.')
    if 'context_result' in report:
        print('Context:', report['context_result'])
    if confidence != 'explicit':
        print('If you know your harness, run: python3 ~/dotfiles/environments/provider.py bridge --provider <provider> (only missing context files are created).')
    for p in ([provider] if confidence == 'explicit' and provider in GUIDANCE else PROVIDERS):
        print(p + ': ' + GUIDANCE[p])
    print('Read ~/dotfiles/AGENTS.md and the nearest project AGENTS.md. Use native model authentication and scoped MCP grants; never copy provider credentials.')
    print('Verify in the actual agent shell: export PATH="$HOME/.local/bin:$PATH"; bash ~/dotfiles/environments/verify.sh agent')


if __name__ == '__main__':
    main()
