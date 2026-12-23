import {execFileSync} from 'node:child_process'
import {existsSync,lstatSync,realpathSync,readFileSync} from 'node:fs'
import {join} from 'node:path'
import {fileURLToPath} from 'node:url'
import {parse} from 'smol-toml'
import {git,check,digest,base,names} from './upstreams.mjs'

const worker = fileURLToPath(new URL('../.build/workstation',import.meta.url))
const clean = s => typeof s === 'string' && s.length <= 500 && s.trim() && !/[\x00-\x1f\x7f]/.test(s)
const normalized = s => s.normalize('NFKC').toLowerCase()
const eligible = path => clean(path) &&
  !/(^|\/)(\.|vendor\/|node_modules\/|target\/|dist\/|build\/|generated\/|secrets?\/)|credential|private.key|\.generated\./i.test(path)

const sourceFile = path => eligible(path) && /\.(blood|rs|[cm]?[jt]sx?)$/.test(path)

export function enroll(path, include=[]) {
  const root = realpathSync(path)
  check(root !== '/' && git(root,'rev-parse','--show-toplevel').trimEnd() === root, 'Expected a Git project root')
  if (include.length) {
    const pending = new Set(git(root,'ls-files','--others','--exclude-standard','-z','--',...include).split('\0'))
    for (const file of include) check(sourceFile(file) && pending.has(file) && regular(root,file),
      'Expected an untracked, non-ignored source file relative to the root')
  }
  return {id:digest(root).slice(0,12), name:root.split('/').pop(), root, include}
}

function regular(root, path) {
  const file = join(root,path)
  const stat = lstatSync(file,{throwIfNoEntry:false})
  return stat?.isFile() && realpathSync(file) === file
}

function watches(project, root, tracked) {
  const file = '.agents/upstream.toml'
  const local = 'watches/' + project.id + '.toml'
  let items = []
  for (const [dir,path] of [[project.root,file],[root,local]]) {
    if (!existsSync(join(dir,path))) continue
    check((dir === root || tracked.has(file)) && regular(dir,path), 'Untracked or redirected watch manifest')
    check(lstatSync(join(dir,path)).size <= 128*1024, 'Watch manifest too large')
    const config = parse(readFileSync(join(dir,path),'utf8'))
    check(config.version === 1 && Array.isArray(config.watch), 'Expected version 1 watch manifest')
    items = items.concat(config.watch)
  }
  const seen = new Set()
  for (const row of items) {
    const {id,upstream,implementation,keywords,reason,review_when,symbol} = row
    check(clean(id) && /^[a-z0-9-]+$/.test(id) && !seen.has(id) && names.includes(upstream), 'Invalid or duplicate watch')
    seen.add(id)
    check(eligible(implementation) && tracked.has(implementation) && regular(project.root,implementation),
      'Missing or unsafe watch target for '+id)
    check(clean(reason) && clean(review_when) && (!symbol || clean(symbol)) &&
      Array.isArray(keywords) && keywords.length && keywords.length <= 16 &&
      keywords.every(k => clean(k) && k.length <= 150), 'Invalid keywords or rationale for '+id)
    // A manifest may name a local symbol independent of the upstream phrase.
    // Never trust a line number supplied by the project.
    delete row.line
    delete row.automatic
    const target = join(project.root,implementation)
    if (symbol && lstatSync(target).size <= 512*1024) {
      const line = readFileSync(target,'utf8').split('\n').findIndex(s=>s.includes(symbol))
      if (line >= 0) row.line = line+1
    }
  }
  return items
}

// Index explicit library references only. Never infer adoption from a file extension alone.
export function inventory(project, root) {
  check(enroll(project.root).id === project.id,'Project moved')
  const list = (...opts) => git(project.root,'ls-files','-z',...opts).split('\0').filter(Boolean)
  const tracked = new Set(list('--cached'))
  for (const path of list('--cached','--ignored','--exclude-standard')) tracked.delete(path)
  if (project.include?.length) {
    const pending = new Set(list('--others','--exclude-standard','--',...project.include))
    for (const file of project.include) if (pending.has(file) && sourceFile(file)) tracked.add(file)
  }
  const entries = watches(project,root,tracked)
  const index = {}
  let bytes = 0
  for (const path of tracked) {
    if (!sourceFile(path) || !regular(project.root,path)) continue
    const file = join(project.root,path)
    const {size,mtimeMs,ctimeMs,ino} = lstatSync(file)
    if (size > 512*1024) continue
    bytes += size
    check(bytes <= 64*1024*1024,'Project exceeds 64 MiB source budget')
    const key = digest(['line-v2',path,size,mtimeMs,ctimeMs,ino].join('\0'))
    const cached = project.index?.[key]
    if (cached) {
      entries.push(...cached)
      index[key] = cached
      continue
    }
    const start = entries.length
    const text = readFileSync(file,'utf8')
    const upstream = path.endsWith('.blood') ? 'blood' : path.endsWith('.rs') ? 'rune' : 'psychoscript'
    if (upstream === 'psychoscript' && !/['"]psychoscript(?:\/effect)?['"]/.test(text)) continue
    const symbols = JSON.parse(execFileSync(worker,['index',upstream],{input:text,timeout:5000}))
    for (const {symbol,line} of symbols) {
      if (symbol.length > 150) continue
      entries.push({id:'ref-'+digest(path+'\0'+symbol).slice(0,16),upstream,implementation:path,
        symbol,line,keywords:[symbol],reason:'Qualified reference found in project source',
        automatic:true})
    }
    index[key] = entries.slice(start)
  }
  project.index = index
  check(entries.length <= 5000, 'Project exceeds 5000 references')
  return entries
}

export function match(project, watches, source, before, sha, lines) {
  const relevant = watches.filter(w => w.upstream === source)
  return [true,false].flatMap(qualified => matchGroup(project,
    relevant.filter(w=>Boolean(w.automatic)===qualified),source,before,sha,lines,qualified))
}

function matchGroup(project, watches, source, before, sha, lines, qualified) {
  const grouped = new Map()
  const key = text => qualified ? text : normalized(text)
  for (const watch of watches) {
    for (const phrase of watch.keywords.map(key)) {
      if (!grouped.has(phrase)) grouped.set(phrase,[])
      grouped.get(phrase).push(watch)
    }
  }
  const phrases = [...grouped.keys()]
  if (!phrases.length || !lines.length) return []
  const input = JSON.stringify({qualified,phrases,changes:lines.map(l => key(l.text))})
  const hits = JSON.parse(execFileSync(worker,['match'],{input,timeout:30000,maxBuffer:8<<20}))
  return hits.flatMap(hit => {
    const phrase = phrases[hit.phrase]
    const {path,line,text,removed,previous,replacement} = lines[hit.line]
    const revision = removed ? before : sha
    const kind = removed ? 'Removed line' : /deprecated|obsolete/i.test(text) ? 'Deprecation mention'
      : path.endsWith('.md') || path.endsWith('/guide_data.blood') ? 'Documentation'
      : /(?:^|[/_.])tests?[./]/.test(path) ? 'Test change'
      : previous ? 'Edited line' : 'Added line'
    const review = {
      'Removed line': 'Look for a replacement or a moved definition before migrating this use.',
      'Deprecation mention': 'Check the recommended replacement and the earliest release that supports it.',
      'Documentation': 'Compare the new guidance with the version pinned by this project.',
      'Test change': 'Check whether the upstream test covers a case missing from the local tests.',
      'Edited line': 'Compare the arguments and return value before updating this call.',
      'Added line': 'Check whether this is a new usage example or a change to the API itself.'
    }[kind]
    const excerpt = t => {
      if (!t) return null
      const clean = t.replace(/[\x00-\x1f\x7f]/g,' ')
      if (clean.length <= 400) return clean
      const start = Math.max(0,key(clean).indexOf(phrase)-100)
      return ((start ? '…' : '')+clean.slice(start,start+398)+(start+398 < clean.length ? '…' : '')).toWellFormed()
    }
    const change = {kind,path,line,revision,old:excerpt(removed ? text : previous),
      next:excerpt(removed ? replacement : text)}
    return grouped.get(phrase).map(w => ({
      id:digest([project.id,w.id,normalized(phrase),path,...(removed ? ['removed'] : []),text].join('\0')).slice(0,20),
      project:project.id, name:project.name, watch:w.id, implementation:w.implementation,
      automatic:Boolean(w.automatic), symbol:w.symbol ?? null, reason:w.reason, review:w.automatic ? review : w.review_when,
      localLine:w.line ?? null, change, source, keyword:phrase, before, sha,
      evidence:base(source)+'/blob/'+revision+'/'+path.split('/').map(encodeURIComponent).join('/')+'#L'+line,
      confidence:'low', state:'open'
    }))
  })
}
