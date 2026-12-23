import {DatabaseSync} from 'node:sqlite'
import {mkdirSync, realpathSync, existsSync, writeFileSync, renameSync, lstatSync} from 'node:fs'
import {join} from 'node:path'
import {git, branches, base, check, names, fetchSource, changesBetween, stage, activate} from './upstreams.mjs'
import {enroll, inventory, match} from './projects.mjs'

const initial = () => ({version:1, sources:{}, projects:[], findings:[], active:{}, previous:{}})
const day = 86400000
const brief = item => ({id:item.id, name:item.name, references:item.count, error:item.error})

export function report(state, now = Date.now()) {
  const sources = names.map(name => {
    const s = state.sources[name] || {}
    const active = state.active[name]?.sha
    return {name, branch:branches[name], ...s, active, pending: Boolean(s.skills?.length && state.active[name]?.skillHash !== s.skillHash),
      stale: Boolean(s.error || !s.synced || now-Date.parse(s.synced) > day*2)}
  })
  const findings = state.findings.filter(f => !f.absent && (f.state === 'open' ||
      (f.state === 'deferred' && f.until <= now))).map(f => ({...f,state:'open'}))
  return {version:1, stale:sources.some(s=>s.stale) || state.projects.some(p=>p.error),
    sources, projects:state.projects.map(brief), findings:findings.sort((a,b)=>a.id.localeCompare(b.id))}
}

// Reconcile findings with the latest successful inventory. Preserve
// the original finding and decisions if a reference disappears and returns.
function reindex(state,p,root) {
  const items = inventory(p,root)
  const current = new Map(items.map(w=>[w.id,w]))
  for (const f of state.findings) {
    if (f.project!==p.id) continue
    const w = current.get(f.watch)
    if (f.automatic ?? (f.watch.startsWith('ref-') && f.reason==='Qualified reference found in project source')) {
      f.absent = !w?.automatic
    }
    if (w && w.implementation===f.implementation && w.symbol===f.symbol) f.localLine = w.line ?? null
  }
  p.count = items.length
  delete p.error
  return items
}

function synchronize(state, root, selected, fetch, now) {
  const projects = state.projects.filter(p => !selected || p.id === selected)
  check(!selected || projects.length,'Unknown project')
  const indexes = new Map()
  for (const p of projects) {
    try {
      indexes.set(p.id,reindex(state,p,root))
    } catch (e) {
      p.error = 'Index failed. Check root and watch targets.'
    }
  }
  for (const name of names) {
    const last = state.sources[name]
    try {
      const {repo,sha,release,releaseError} = fetch(root,name)
      const snapshot = last?.sha === sha && last.skillHash !== undefined && existsSync(last.snapshot) ? last : stage(root,name,repo,sha)
      const changedApps = name==='blood' && last?.sha && last.sha!==sha
        ? [...new Set(git(repo,'diff','--name-only','-z',last.sha,sha,'--','apps').split('\0')
          .map(file=>file.split('/')[1]).filter(app=>/^b[a-z0-9-]+$/.test(app)))]
        : last?.changedApps || []
      const changes = new Map()
      const staged = []
      for (const p of projects) {
        if (!indexes.has(p.id)) continue
        const before = p.cursors[name]
        if (!before || before === sha) continue
        if (!changes.has(before)) changes.set(before,changesBetween(repo,before,sha))
        staged.push(...match(p,indexes.get(p.id),name,before,sha,changes.get(before)))
      }
      const known = new Set(state.findings.map(f => f.id))
      for (const item of staged) {
        if (!known.has(item.id)) state.findings.push(item)
        known.add(item.id)
      }
      for (const p of projects) if (indexes.has(p.id)) p.cursors[name] = sha
      state.sources[name] = {...snapshot, release:releaseError ? last?.release : release, releaseError, changedApps, synced:new Date(now).toISOString(), error:undefined}
    } catch (e) {
      state.sources[name] = {...last,error:e.message.startsWith('git ') ? e.message : 'Scan incomplete. Check snapshots, limits and matcher.'}
    }
  }
  return report(state,now)
}

function apply(state, root, home, command, args, fetch, now) {
  const [id, value] = args
  switch(command) {
    case 'sync': case 'scan':
      return synchronize(state,root,id,fetch,now)
    case 'history': {
      const p = state.projects.find(row=>row.id===id)
      check(p && names.includes(value),'Unknown project or upstream')
      const count = Number(args[2])
      check(Number.isInteger(count) && count >= 1 && count <= 100,'Use 1 to 100 commits')
      const sha = p.cursors[value]
      check(sha,'Sync the project before scanning history')
      const repo = join(root,value+'.git')
      const revisions = () => git(repo,'rev-list','--first-parent','--max-count='+(count+1),sha).trim().split('\n')
      let history = revisions()
      if (history.length <= count && git(repo,'rev-parse','--is-shallow-repository').trim()==='true') {
        git(repo,'fetch','--no-tags','--deepen='+count,base(value)+'.git','refs/heads/'+branches[value])
        history = revisions()
      }
      check(history.length > count,'Not enough first-parent history for that range')
      const before = history[count]
      const items = reindex(state,p,root)
      const hits = match(p,items,value,before,sha,changesBetween(repo,before,sha))
      const known = new Set(state.findings.map(f=>f.id))
      const added = hits.filter(f=>!known.has(f.id) && known.add(f.id))
      state.findings.push(...added)
      return {source:value,before,sha,commits:count,added:added.length}
    }
    case 'enroll': {
      const p = enroll(id,args[2])
      check(!state.projects.some(row=>row.id===p.id),'Already enrolled')
      p.count = inventory(p,root).length
      p.cursors = Object.fromEntries(names.map(name=>[name,state.sources[name]?.sha]))
      if (value === '--apply') state.projects.push(p)
      return {...brief(p),applied:value === '--apply'}
    }
    case 'unenroll': {
      check(state.projects.some(row=>row.id===id),'Unknown project')
      if (value === '--apply') {
        state.projects = state.projects.filter(p=>p.id!==id)
        state.findings = state.findings.filter(f=>f.project!==id)
      }
      return {id,applied:value === '--apply'}
    }
    case 'approve': case 'rollback': {
      check(names.includes(id),'Unknown upstream')
      const next = command === 'approve' ? state.sources[id] : state.previous[id]
      check(next && next.sha !== state.active[id]?.sha && !next.error && next.sha === value,'Review the exact skill revision first')
      activate(home,id,next,state.active[id])
      state.previous[id] = state.active[id]
      state.active[id] = next
      return {source:id,active:value}
    }
    case 'review': {
      const open = new Set(report(state,now).findings.map(f=>f.id))
      for (const decision of args) {
        check(['resolve','dismiss','defer'].includes(decision.action) && open.delete(decision.id),
          'Invalid or outdated decision. Reopen the dashboard to review current findings.')
        apply(state,root,home,decision.action,[decision.id,'7'],fetch,now)
      }
      return {saved:args.length}
    }
    case 'dismiss': case 'resolve': case 'defer': case 'reopen': case 'explain': {
      const item = state.findings.find(f=>f.id === id)
      check(item,'Unknown finding')
      if (command === 'explain') return item
      if (command === 'defer') {
        check(/^\d{1,3}$/.test(value) && Number(value)>0,'Use 1 to 999 days')
        item.until = now+day*Number(value)
      } else delete item.until
      item.state = {dismiss:'dismissed',resolve:'resolved',defer:'deferred',reopen:'open'}[command]
      return item
    }
    default: return report(state,now)
  }
}

// A SQLite write transaction serializes scheduled and manual cursor updates.
// Snapshot directories are immutable. Git may advance before the cursor commits.
export function monitor(home, command, args=[], {fetch=fetchSource,now=Date.now()}={}) {
  const root = join(home,'.local/share/dev-stack')
  const path = join(root,'monitor.db')
  const preview = ['enroll','unenroll'].includes(command) && args[1] !== '--apply'
  const read = preview || ['status','explain','projects','opportunities','dashboard','skills'].includes(command)
  if (read && !existsSync(path)) return apply(initial(),root,home,command,args,fetch,now)
  if (!read) {
    let current = home
    for (const part of ['.local','share','dev-stack']) {
      current = join(current,part)
      if (!existsSync(current)) mkdirSync(current,{mode:0o700})
      check(lstatSync(current).isDirectory(),'Refusing redirected state directory')
    }
    check(!(lstatSync(root).mode & 0o077),'Monitor directory must be private (0700)')
  }
  check(realpathSync(root) === root && !lstatSync(path,{throwIfNoEntry:false})?.isSymbolicLink(),'Unsafe monitor path')
  const db = new DatabaseSync(path,{readOnly:read})
  try {
    if (!read) db.exec('CREATE TABLE IF NOT EXISTS monitor(id INTEGER PRIMARY KEY, data TEXT); BEGIN IMMEDIATE')
    const row = db.prepare('SELECT data FROM monitor WHERE id=1').get()
    const state = row ? JSON.parse(row.data) : initial()
    const output = apply(state,root,home,command,args,fetch,now)
    if (!read) {
      db.prepare('INSERT OR REPLACE INTO monitor VALUES(1,?)').run(JSON.stringify(state))
      db.exec('COMMIT')
      const r = report(state,now)
      const summary = [r.projects.length,r.findings.length,r.sources.filter(s=>s.pending).length,
        r.stale ? 'stale' : 'current',new Date(now).toISOString()].join(' ')
      const tmp = join(root,'.summary-'+process.pid)
      writeFileSync(tmp,summary+'\n',{flag:'wx',mode:0o600})
      renameSync(tmp,join(root,'summary'))
    }
    return output
  } finally { db.close() }
}
