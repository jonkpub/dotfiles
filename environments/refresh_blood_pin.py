#!/usr/bin/env python3
"""Refresh release metadata in an isolated checkout; never install or publish.

Fetch the stable release only, verify release digests and exact tag commit,
then update the workstation compiler consumers. Switchblade owns its SDK compiler.
"""
import json
import re
import subprocess
from pathlib import Path
from urllib.request import Request, urlopen

ROOT = Path(__file__).resolve().parents[1]
REPO = 'https://github.com/anomalyco/blood'
FILES = (
    'README.md', 'bin/build-blood-tools', 'bin/build-core', 'bin/dev-stack',
    'bin/with-blood', 'bootstrap.sh', 'build/blood.js', 'core/desktop.blood',
    'core/map.blood', 'docs/dev-stack.md', 'docs/omarchy-mac.md',
    'environments/README.md', 'environments/setup.sh', 'environments/verify.sh',
)
PLATFORMS = ('linux-x86_64', 'linux-arm64', 'macos-arm64')

def version(text):
    if not re.fullmatch(r'\d+\.\d+\.\d+', text):
        raise ValueError('not a stable numeric release')
    return tuple(map(int, text.split('.')))

def release_metadata(release, current, old_hashes, refs, sums):
    tag = release['tag_name']
    if release.get('draft') or release.get('prerelease') or not tag.startswith('v'):
        raise ValueError('not a stable release')
    new = tag[1:]
    if version(new) <= version(current):
        return None
    expected = {f'blood-{new}-{p}.tar.gz' for p in PLATFORMS}
    assets = [a for a in release['assets'] if a['name'] in expected]
    if len(assets) != len(expected) or {a['name'] for a in assets} != expected:
        raise ValueError('release missing a supported platform')
    hashes = {}
    for asset in assets:
        name = asset['name']; digest = asset.get('digest', '')
        if not re.fullmatch(r'sha256:[0-9a-f]{64}', digest or '') or sums.get(name) != digest[7:]:
            raise ValueError('missing or inconsistent release digest: ' + name)
        if asset['browser_download_url'] != f'{REPO}/releases/download/{tag}/{name}':
            raise ValueError('unexpected asset URL')
        platform = name.removeprefix(f'blood-{new}-').removesuffix('.tar.gz')
        hashes[old_hashes[platform]] = digest[7:]
    commit = refs.get('refs/tags/'+tag+'^{}', refs.get('refs/tags/'+tag,''))
    if not re.fullmatch(r'[0-9a-f]{40}', commit):
        raise ValueError('missing tag commit')
    return new, hashes, commit

def fetch(url):
    with urlopen(Request(url, headers={'User-Agent':'dotfiles-blood-pin-refresh'}), timeout=30) as response:
        return response.read(2_000_000)

def official_refs(tag):
    # Use only the official GitHub public API. No local Git config, URL
    # rewriting, credential helpers, or repository-controlled code.
    if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+",tag):
        raise ValueError("invalid stable tag")
    api = "https://api.github.com/repos/anomalyco/blood/git"
    ref = "refs/tags/"+tag
    data = json.loads(fetch(api+"/ref/tags/"+tag))
    if data.get("ref") != ref:
        raise ValueError("unexpected release tag ref")
    obj = data["object"]
    rows = {ref:obj["sha"]}
    for _ in range(5):
        sha,kind = obj["sha"],obj["type"]
        if not re.fullmatch(r"[0-9a-f]{40}",sha):
            raise ValueError("invalid tag object SHA")
        if kind == "commit":
            if sha != rows[ref]:
                rows[ref+"^{}"] = sha
            return rows
        if kind != "tag":
            raise ValueError("unexpected release tag object")
        peeled = json.loads(fetch(api+"/tags/"+sha))
        if peeled.get("sha") != sha:
            raise ValueError("tag object identity mismatch")
        obj = peeled["object"]
    raise ValueError("annotated tag nesting limit exceeded")


def main():
    sumsfile = ROOT/'core/SHA256SUMS'
    current = re.search(r'blood-(\d+\.\d+\.\d+)-linux-x86_64', sumsfile.read_text())[1]
    release = json.loads(fetch('https://api.github.com/repos/anomalyco/blood/releases/latest'))
    new = release['tag_name'].removeprefix('v')
    if version(new) <= version(current):
        print('Already on latest stable Blood:', current); return
    refs = official_refs(release["tag_name"])
    old_hashes = {p: re.search(r'([0-9a-f]{64})  blood-'+re.escape(current)+'-'+re.escape(p)+r'\.tar\.gz',sumsfile.read_text())[1] for p in PLATFORMS}
    sums = {}
    for line in fetch(f'{REPO}/releases/download/v{new}/SHA256SUMS.txt').decode().splitlines():
        if not line.strip():
            continue
        digest,name = line.split()
        if name in sums:
            raise ValueError("duplicate release checksum")
        sums[name] = digest
    result = release_metadata(release,current,old_hashes,refs,sums)
    if result is None: return
    new, hashes, commit = result
    # Preserve the exact predecessor digest for already-installed profiles.
    history = ROOT/'core/BLOOD_HISTORY_SHA256SUMS'
    if not history.exists():
        raise ValueError("missing tracked release history")
    lines = history.read_text().splitlines()
    for platform in PLATFORMS:
        old_row = f"{old_hashes[platform]}  blood-{current}-{platform}.tar.gz"
        same = [row for row in lines if row.split() and row.split()[-1] == old_row.split()[-1]]
        if same and same != [old_row]:
            raise ValueError("conflicting historical digest")
        if not same:
            lines.append(old_row)
    history.write_text("\n".join(lines)+"\n")
    oldrev = re.search(r'^rev=([0-9a-f]{40})$',(ROOT/'bin/build-blood-tools').read_text(),re.M)[1]
    for filename in (*FILES, 'core/SHA256SUMS'):
        p=ROOT/filename; text=p.read_text().replace(current,new).replace(oldrev,commit)
        for old,newhash in hashes.items(): text=text.replace(old,newhash)
        p.write_text(text)
    print(f'Blood {current} -> {new}, {commit}; run migration and tests before publishing')

if __name__ == '__main__': main()
