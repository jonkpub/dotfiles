import {spawnSync} from 'node:child_process'
import {join} from 'node:path'
import {lstatSync,readFileSync} from 'node:fs'
import {homedir} from 'node:os'
import {fileURLToPath} from 'node:url'
import {check} from './upstreams.mjs'
import {configs,edit} from './configs.mjs'
import {integrations,applyIntegrations} from './integrations.mjs'
import {monitor} from './monitor.mjs'

const time = iso => iso ? iso.slice(0,16).replace('T',' ')+' UTC' : 'Never synced'
function nextSync() {
  const home = homedir()
  const desktop = join(home,'.config/autostart/org.jonkpub.dev-stack.desktop')
  const stamp = join(home,'.local/share/dev-stack/next-sync')
  try {
    if (!lstatSync(desktop).isFile() || !lstatSync(stamp).isFile()) return ''
    const next = Number(readFileSync(stamp,'utf8'))*1000
    if (!Number.isFinite(next) || next <= 0) return ''
    return next < Date.now()-60000 ? 'Sync overdue' : 'Next '+time(new Date(next).toISOString())
  } catch { return '' }
}

// Keep the linked evidence intact. The feed quotes a test name or the first
// changelog sentence where available, without inferring an API break.
function feedText(f) {
  const watched = !(f.automatic ?? f.watch.startsWith('ref-'))
  const title = f.symbol || f.keyword
  const kind = f.change?.kind || 'Keyword match'
  const prompt = watched && f.review.match(/^(.{8,64}?)\.\s+(.+)$/u)
  const headline = prompt ? prompt[1] : 'Review '+title
  const review = prompt ? prompt[2] : f.review
  const raw = (f.change?.next || f.change?.old || '').trim()
  let summary = raw
  if (kind==='Test change') {
    const name = raw.match(/^test\s+"(.+)"\s*\{?$/u)?.[1]
    if (name) summary = '“'+name+'”'
  }
  if (kind==='Documentation') {
    const line = raw.replace(/^[-*]\s+/,'').replaceAll('`','')
    summary = line.match(/^.+?[.!?](?=\s|$)/u)?.[0] || line
  }
  return {watched,title,kind,headline,review,summary}
}

export function snapshot(data,tools) {
  const last = data.sources.map(s=>s.synced).filter(Boolean).sort().at(-1)
  return {
    font:fileURLToPath(new URL("../dashboard/fonts/OpenMono-Regular.ttf",import.meta.url)),
    tab:0,detail:false,focused:false,stamp:time(last), schedule:nextSync(), stale:data.stale,
    projects:data.projects.map(p=>({title:p.name,detail:p.error || p.id,badge:p.references+' references',
      proof:data.findings.filter(f=>f.project===p.id).length+' open findings'})),
    sources:data.sources.map(s=>({title:'anomalyco/'+s.name,detail:s.error || time(s.synced),
      badge:s.pending ? 'Skill review' : s.stale ? 'Check sync' : 'Current',
      proof:['Branch     '+s.branch, 'Revision   '+(s.sha || 'No baseline'),
        ...(s.release ? ['Release    '+s.release] : []),
        ...(s.changedApps?.length ? ['Changed    '+s.changedApps.join(', ')] : []), 'Skills     '+(s.skills?.join(', ') || 'None staged'),
        'Active     '+(s.active || 'None')].join('\n')})),
    findings:data.findings.map(f=>({
      id:f.id, ...feedText(f), project:f.name, source:f.source,
      local:f.implementation+(f.localLine ? ':'+f.localLine : ''),
      file:f.implementation.split('/').slice(-2).join('/')+(f.localLine ? ':'+f.localLine : ''),
      keyword:f.keyword,
      from:f.before.slice(0,8), to:f.sha.slice(0,8),
      path:f.change ? f.change.path+':'+f.change.line : f.evidence,
      old:f.change?.old || '', next:f.change?.next || '',
      reason:f.reason, evidence:f.evidence
    })).sort((a,b)=>Number(b.watched)-Number(a.watched)||a.source.localeCompare(b.source)||a.project.localeCompare(b.project)||a.title.localeCompare(b.title)),
    tools:tools.map(t=>({
      name:t.name, version:t.version || (t.available?'unknown':'—'), release:t.release || '—',
      tap:t.formula || '—', pin:t.pinned || '—', replaces:t.replacement || '—',
      status:t.status || 'Missing', stale:Boolean(t.stale)
    }))
  }
}

export function dashboard(data,getTools,options) {
  const view = snapshot(data,getTools())
  view.configs = configs()
  view.tab = ['review','projects','upstreams','toolchain','config','integrations'].indexOf(options.tab ?? 'review')
  check(view.tab>=0 && !(options.focus && view.tab!==0),'Use a valid tab and focus only in review')
  view.detail = Boolean(options.detail || options.focus)
  if (options.focus) {
    view.focused = true
    const i = view.findings.findIndex(f=>f.id===options.focus)
    check(i>=0,'Unknown or closed finding')
    view.findings.unshift(...view.findings.splice(i,1))
  }
  const binary = fileURLToPath(new URL('../.build/dashboard',import.meta.url))
  view.integrations=integrations()
  let decisions
  while (true) {
    // Preview state ignores input. Only run the host's minimum headless timeline.
    const result = spawnSync(binary,options.text ? ['--text'] : options.render ? ['--headless-render',options.render,'--frames','16'] : [],{
      env:{...process.env,LD_LIBRARY_PATH:[fileURLToPath(new URL("../.build",import.meta.url)),process.env.LD_LIBRARY_PATH].filter(Boolean).join(":")},
      input:JSON.stringify(view),encoding:'utf8',stdio:['pipe',options.text?'inherit':'pipe','inherit']})
    check(!result.error,'Run bin/build-dashboard or bin/build-stack dashboard first')
    check(result.status===0,'Window unavailable. Try bin/dev-stack dashboard --text')
    if (options.text || options.render || !result.stdout.trim()) return
    decisions=JSON.parse(result.stdout)
    if (typeof decisions==='string') return edit(decisions)
    if (Array.isArray(decisions)) break
    const results=applyIntegrations(decisions.integrations)
    view.tab=5
    view.tools=snapshot(data,getTools()).tools
    view.schedule=nextSync()
    view.integrations=integrations(results)
  }
  const known = new Set(view.findings.map(f=>f.id))
  check(Array.isArray(decisions) && decisions.every(d=>known.has(d.id)),'Invalid dashboard response')
  const {saved} = monitor(homedir(),'review',decisions)
  console.log('Saved review decisions:',saved)
}
