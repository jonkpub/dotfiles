import {execFileSync} from 'node:child_process'
import {createHash} from 'node:crypto'
import {join, dirname} from 'node:path'
import {mkdirSync, existsSync, writeFileSync, readFileSync, renameSync, mkdtempSync,
  rmSync, lstatSync, readlinkSync, symlinkSync, realpathSync, readdirSync} from 'node:fs'

export const branches = Object.freeze({
  blood:'dev', rune:'dev', psychoscript:'dev', 'anomaly-rune-ui':'main',
  thorn:'dev', casket:'dev', 'homebrew-tap':'master'
})
export const names = Object.keys(branches)
export const digest = input => createHash('sha256').update(input).digest('hex')
export const base = name => 'https://github.com/anomalyco/' + name
export const check = (ok, message) => { if (!ok) throw new Error(message) }
export function git(cwd, ...args) {
  try {
    return execFileSync('git', ['-c', 'core.hooksPath=/dev/null', '-c', 'core.fsmonitor=false',
      '--no-pager', ...args], {cwd, encoding:'utf8', maxBuffer:32<<20, timeout:180000,
      stdio:['ignore','pipe','pipe'], env:{...process.env, GIT_TERMINAL_PROMPT:'0', GIT_LITERAL_PATHSPECS:'1'}})
  } catch (err) {
    throw new Error('git ' + args[0] + ' failed (' + (err.code || err.status) + ')')
  }
}

export function fetchSource(root, name) {
  const repo = join(root, name + '.git')
  if (!existsSync(repo)) git(root, 'init', '--bare', '-q', repo)
  const ref = 'refs/heads/'+branches[name]
  const first = !git(repo,'for-each-ref','--format=%(refname)',ref).trim()
  git(repo, 'fetch', '--no-tags', ...(first ? ['--depth=1'] : []),
      base(name) + '.git', '+'+ref+':'+ref)
  const sha = git(repo,'rev-parse',ref).trim()
  if (name==='homebrew-tap') return {repo,sha}
  // A tag lookup failure should not block code and skill sync.
  try {
    const tags = git(repo,'ls-remote','--refs','--tags',base(name)+'.git','refs/tags/v[0-9]*')
    return {repo,sha,release:latestTag(tags)}
  } catch { return {repo,sha,releaseError:true} }
}

export function latestTag(tags) {
  const versions = [...tags.matchAll(/refs\/tags\/v(\d+\.\d+\.\d+)$/gm)].map(m=>m[1])
  return versions.sort((a,b)=>a.localeCompare(b,'en',{numeric:true})).at(-1) || null
}

// Parse zero-context patches per file, keeping each side pinned to its own revision.
export function changesBetween(repo, before, sha) {
  if (!before || before === sha) return []
  git(repo, 'merge-base', '--is-ancestor', before, sha)
  const changed = git(repo, 'diff', '--no-renames', '--diff-filter=AMD', '--name-only', '-z', before, sha)
    .split('\0').filter(path => /\.(md|blood|rs|tsx?|[cm]?js|rb|toml|zig|c|h)$/.test(path) &&
      !/(^|\/)(vendor|generated|fixtures|target)\//.test(path))
  check(changed.length <= 2000, 'Diff exceeds 2000 files. Review before rebaselining.')
  const result = []
  let size = 0
  for (const path of changed) {
    const patch = git(repo, 'diff', '--no-ext-diff', '--no-textconv', '--no-renames', '-U0', before, sha, '--', path)
    let old, next, pair, previous
    for (const row of patch.split('\n')) {
      const hunk = /^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/.exec(row)
      if (hunk) {
        old = Number(hunk[1])
        next = Number(hunk[3])
        // Only show before and after together for unambiguous one-line edits.
        pair = !hunk[2] && !hunk[4]
        previous = undefined
      } else if (old !== undefined && /^[+-]/.test(row)) {
        const removed = row.startsWith('-')
        const line = removed ? old++ : next++
        const text = row.slice(1).trim()
        size += text.length
        check(size <= 12_000_000 && result.length < 200000, 'Diff exceeds scan budget')
        if (!text) continue
        const change = {path,line,text,removed}
        if (pair && removed) previous = change
        if (pair && !removed && previous) {
          change.previous = previous.text
          previous.replacement = text
        }
        result.push(change)
      }
    }
  }
  // The matcher takes one hit per phrase. Prefer current code over removed lines.
  return result.sort((a,b)=>Number(a.removed)-Number(b.removed))
}

function treeHash(dir) {
  const files = readdirSync(dir, {recursive:true}).sort().map(path => {
    const file = join(dir, path)
    const stat = lstatSync(file)
    check(stat.isDirectory() || stat.isFile(), 'Unexpected skill entry')
    return [path, stat.isFile() ? digest(readFileSync(file)) : null]
  })
  return digest(JSON.stringify(files))
}

// Read formula metadata as data. Never evaluate fetched Ruby during a sync.
function formulaVersions(repo,sha) {
  const files = git(repo,'ls-tree','-z','--name-only',sha).split('\0')
  const releases = {}
  for (const file of files.filter(f=>/^[a-z][a-z0-9-]{0,60}\.rb$/.test(f)).slice(0,100)) {
    const version = /^ *version +"([0-9]+(?:\.[0-9]+){1,3})" *$/m.exec(git(repo,'show',sha+':'+file))
    if (version) releases[file.slice(0,-3)] = version[1]
  }
  return releases
}

export function stage(root, name, repo, sha) {
  const dir = join(root, 'snapshots', name)
  mkdirSync(dir, {recursive:true})
  const temp = mkdtempSync(join(dir, '.incoming-'))
  const paths = git(repo, 'ls-tree', '-r', '-z', sha, '--', 'README.md', 'skills').split('\0')
  let size = 0
  const skills = []
  for (const entry of paths) {
    const match = /^100(?:644|755) blob ([a-f0-9]+)\t(README\.md|skills\/[a-z0-9-]+\/[a-zA-Z0-9_./-]+\.md)$/.exec(entry)
    if (!match) continue
    const [, oid, path] = match
    check(!path.split('/').includes('..'), 'Invalid path')
    const content = git(repo, 'cat-file', 'blob', oid)
    size += content.length
    check(size < 4000000, 'Skill snapshot exceeds limit')
    mkdirSync(dirname(join(temp, path)), {recursive:true})
    writeFileSync(join(temp, path), content)
    if (/^skills\/[^/]+\/SKILL.md$/.test(path)) skills.push(path.split('/')[1])
  }
  const hash = treeHash(temp)
  const snapshot = join(dir, sha)
  if (!existsSync(snapshot)) renameSync(temp, snapshot)
  else rmSync(temp,{recursive:true})
  check(treeHash(snapshot) === hash, 'Modified snapshot')
  const skillHash = skills.length ? treeHash(join(snapshot,'skills')) : null
  const releases = name==='homebrew-tap' ? formulaVersions(repo,sha) : {}
  return {sha, hash, skills, skillHash, snapshot, releases}
}

// Only explicit approval may point an agent harness at new instructions.
export function activate(home, name, source, previous) {
  check(source && source.skills.length, 'No staged skills')
  check(treeHash(source.snapshot) === source.hash, 'Modified snapshot')
  const dir = join(home,'.agents','skills')
  mkdirSync(dir, {recursive:true})
  check(realpathSync(dir) === dir, 'Refusing redirected skills root')
  const updates = []
  for (const skill of source.skills) {
    const link = join(dir, name === skill ? name : name + '-' + skill)
    const target = join(source.snapshot, 'skills', skill)
    const existing = lstatSync(link, {throwIfNoEntry:false})
    updates.push({link,target,existing})
    if (existing) {
      check(previous && existing.isSymbolicLink() &&
        readlinkSync(link) === join(previous.snapshot,'skills',skill), 'Skill is user-owned')
    }
  }
  for (const {link,target,existing} of updates) {
    if (!existing) symlinkSync(target,link)
    else {
      const pending = link + '.next-' + process.pid
      symlinkSync(target, pending)
      renameSync(pending, link)
    }
  }
}
