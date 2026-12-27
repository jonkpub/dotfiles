#!/usr/bin/env python3
"""One portable environment contract; projections are output, never auto-written."""
import argparse
import json
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def manifest():
    data = json.loads((ROOT / '.agent').read_text())
    if set(data) != {'install', 'terminals'} or not isinstance(data['install'], str) or not data['install'].strip() or data['terminals'] != []:
        raise ValueError('expected the portable v1 install command and empty terminals list')
    return data


def render(provider, data):
    if provider in ('cursor', 'antigravity'):
        return json.dumps(data, indent=2) + '\n'
    # Codex/OpenCode use a shell setup entry point, not a repo JSON file.
    return data['install'] + '\n'


def main():
    p = argparse.ArgumentParser(description=__doc__)
    sub = p.add_subparsers(dest='action', required=True)
    r = sub.add_parser('render', help='print a provider-compatible projection')
    r.add_argument('provider', choices=['cursor', 'antigravity', 'codex', 'opencode', 'shell'])
    i = sub.add_parser('install', help='preview the local trusted contract, or explicitly execute it')
    i.add_argument('--apply', action='store_true')
    d = sub.add_parser('detect', help='inspect capabilities without changing anything')
    d.add_argument('--provider', choices=['auto','unknown','cursor','antigravity','codex','opencode'], default='auto')
    args = p.parse_args()
    data = manifest()
    if args.action == 'detect':
        return subprocess.run(['python3', str(ROOT/'environments/provider.py'), 'guide', '--provider', args.provider], check=False).returncode
    if args.action == 'render':
        print(render(args.provider, data), end='')
    elif not args.apply:
        print(data['install'])
    else:
        return subprocess.run(['bash', '-c', data['install']], check=False).returncode
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
