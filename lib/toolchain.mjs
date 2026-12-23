// All executable names come from the Blood planner. Upstream metadata is data only.
import {spawnSync} from 'node:child_process'
import {fileURLToPath} from 'node:url'
import {check} from './upstreams.mjs'

const common = fileURLToPath(new URL('../profiles/common/', import.meta.url))
const bundle = fileURLToPath(new URL('../profiles/darwin/Brewfile.anomaly', import.meta.url))
const pins = {blood:'0.0.20',thorn:'0.3.12'}
const replacements = {bgrep:'rg',bfd:'fd',bdu:'du',bjq:'jq',bawk:'awk',bdiff:'diff',bsort:'sort'}
const preview = new Set(['bjq','bawk'])
function probe(name,args,path) {
  const r = spawnSync(name,args,{env:{...process.env,PATH:path},encoding:'utf8',timeout:3000,maxBuffer:65536,killSignal:'SIGKILL'})
  return r.status===0 ? r.stdout || r.stderr : ''
}

export function inventory(tools, sources, path=process.env.PATH) {
  const tap = sources.find(s=>s.name==='homebrew-tap')
  const passed = new Set(probe('/bin/bash',[common+'blood.sh','--report',common],path).trim().split('\n'))
  return tools.map(({name,available})=>{
    // GUI entry points may launch a window even when given --version.
    const launcher = ['graft','darkline-desktop','dotfiles-route'].includes(name)
    const version = available && !launcher ? probe(name,['--version'],path).match(/\bv?(\d+\.\d+(?:\.\d+){0,2})\b/)?.[1] : null
    const replacement = replacements[name] || null
    const pinned = pins[name] || null
    const source = sources.find(s=>s.name===name)
    const release = source?.release || null
    const formula = tap?.releases?.[name] || null
    const compatible = replacement ? passed.has(replacement+' '+name) : null
    const status = !available ? 'Missing' : launcher ? 'Available' : !version ? 'Unverified'
      : pinned && version!==pinned ? 'Pin mismatch'
      : replacement && !compatible ? 'Keep original'
      : replacement && preview.has(name) ? 'Preview'
      : replacement ? 'Ready' : pinned ? 'Pinned' : 'Installed'
    return {name,available,version:version || null,pinned,release,formula,replacement,compatible,status,
      stale:Boolean(tap?.stale || source?.stale || source?.releaseError)}
  })
}

export function provision(apply) {
  const args = ['bundle','install','--no-upgrade','--file',bundle]
  if (apply) {
    check(['darwin','linux'].includes(process.platform) &&
      (process.platform==='darwin' ? process.arch==='arm64' : ['arm64','x64'].includes(process.arch)),
      'Anomaly tap requires Apple Silicon or Linux x64/arm64')
    const result = spawnSync('brew',args,{stdio:['ignore',2,2]})
    check(!result.error,'Homebrew is required for the optional tap bundle')
    check(result.status===0,'Homebrew bundle failed. Check the output above.')
  }
  return {tap:'anomalyco/tap',applied:apply,command:['brew',...args],pins}
}
