import {accessSync,constants,existsSync,lstatSync,readFileSync,realpathSync,renameSync,unlinkSync,writeFileSync} from 'node:fs'
import {spawnSync} from 'node:child_process'
import {homedir} from 'node:os'
import {delimiter,dirname,join} from 'node:path'
import {fileURLToPath} from 'node:url'
import {check} from './upstreams.mjs'

const root=fileURLToPath(new URL('..',import.meta.url))
const bin=name=>join(root,'bin',name)
const local=name=>join(homedir(),'.local/share/workstation',name)
const exists=path=>lstatSync(path,{throwIfNoEntry:false})
function available(command) {
  return process.env.PATH.split(delimiter).some(dir=>{
    try { accessSync(join(dir,command),constants.X_OK); return true } catch { return false }
  })
}
function run(command,args,input) {
  const result=spawnSync(command,args,{input,stdio:[input?'pipe':'inherit','inherit','inherit']})
  check(result.status===0,'Could not run '+command.split('/').pop()+'. Check the terminal and retry.')
}

const ocPath=()=>local('opencode-cli.json')
function openCodeMode() {
  if (!exists(ocPath())?.isFile()) return 0
  try {
    const mode=JSON.parse(readFileSync(ocPath(),'utf8')).theme?.mode
    return mode==='dark'?1:mode==='light'?2:0
  } catch { return 0 }
}
const niriPath=()=>join(process.env.XDG_CONFIG_HOME || join(homedir(),'.config'),'niri/config.kdl')
const include=()=> 'include '+JSON.stringify(join(root,'config/desktop/niri.kdl'))

// Labels are display data. The installer accepts only the matching IDs and mode indices.
export function integrations(results=new Map()) {
  const linux=process.platform==='linux'
  const canInstallApps=linux || process.arch==='arm64' || available('brew')
  const items=[]
  function add(id,name,note,present,modes=[],mode=0,blocked='') {
    const outcome=results.get(id)
    items.push({id,name,note,status:blocked || (present?'Available':'Install'),enabled:!blocked,
      modes,mode:outcome?.mode ?? mode,result:outcome?.result || '',failed:outcome?.failed || false})
  }
  const app=(id,name,note,modes,mode=0)=>add(id,name,note,available(id),modes,mode,
    canInstallApps || available(id)?'':'Needs Homebrew')
  app('opencode','OpenCode','Choose the appearance of workspace code on this machine.',
    ['Repo defaults','Dark','Light'],openCodeMode())
  app('hex','Hex','Local dictation. Choose how the dictation shortcut works.',
    ['Keep settings','Hold','Toggle'])
  if (linux) add('darkline','Darkline','Read PDFs or inspect them from the terminal.',
    available('darkline') && available('darkline-desktop'),['Reader + CLI','CLI only'])
  // Restricted-license app is deliberately not installable through the
  // generic batch/picker. The explicit CLI displays terms before apply.
  add('transfuse','Transfuse','Local synthetic HTTP fixtures. Preview with workspace apps --only transfuse.',
    false,[],0,'Explicit license opt-in')
  add('bleed','Bleed','Local editable design files. Preview with workspace apps --only bleed.',
    false,[],0,'Explicit source build')
  add('blood','Blood tools','Build seventeen pinned command-line utilities for your shell.',
    ['blood-tools','bgrep','bfd','bdu','bjq','bawk','bdiff','bsort','bcsv','btoml','bpm','bhash','bwc','bsed','blood-sd','blood-loc','bbat'].every(name=>existsSync(join(root,'.build/blood-bin',name))))
  add('graft','Graft','Open this checkout in a Git desktop app. Builds with Rust if missing.',available('graft'))
  add('netwatch','Netwatch','Check for a local route without sending traffic. Builds with Rust if missing.',available('dotfiles-route'))
  if (linux) {
    const file=niriPath()
    const ready=available('niri') && exists(file)?.isFile()
    let linked=false
    if (ready) {
      try { linked=readFileSync(file,'utf8').split('\n').includes(include()) }
      catch { /* Reading a private config may be restricted. The apply step reports the error. */ }
    }
    add('niri','Niri shortcuts','Include dashboard, Graft and Hex shortcuts in your Niri config.',
      linked,[],0,linked?'Included':ready?'':'Needs Niri config')
  }
  const job='org.jonkpub.dev-stack'
  const scheduled=linux?['.config/autostart/'+job+'.desktop','.config/systemd/user/'+job+'.timer']:
    ['Library/LaunchAgents/'+job+'.plist']
  const installed=scheduled.some(path=>existsSync(join(homedir(),path)))
  add('daily','Daily sync','Refresh public upstreams and the private system map once a day.',
    installed,installed?['Enable','Disable']:['Enable'])
  return items
}

function setOpenCode(mode) {
  const file=ocPath()
  check(realpathSync(dirname(file))===dirname(file),'Refusing a redirected settings directory.')
  check(!exists(file) || exists(file).isFile(),'Refusing redirected OpenCode settings.')
  if (exists(file)) {
    const current=readFileSync(file,'utf8')
    const defaults=JSON.parse(readFileSync(join(root,'config/desktop/opencode.json'),'utf8'))
    check(['light','dark'].some(mode=>current===JSON.stringify({...defaults,theme:{...defaults.theme,mode}})+'\n'),
      'Keeping customized OpenCode settings. Review the local override first.')
  }
  if (!mode) {
    if (exists(file)) unlinkSync(file)
    return
  }
  const config=JSON.parse(readFileSync(join(root,'config/desktop/opencode.json'),'utf8'))
  config.theme={...config.theme,mode:mode===1?'dark':'light'}
  const temp=file+'.'+process.pid
  writeFileSync(temp,JSON.stringify(config)+'\n',{flag:'wx',mode:0o600})
  renameSync(temp,file)
}

function addShortcuts() {
  const file=niriPath()
  check(realpathSync(file)===file && exists(file).isFile(),'Niri requires a regular config file.')
  const original=readFileSync(file,'utf8')
  const temp=file+'.workspace-'+process.pid
  writeFileSync(temp,original+'\n'+include()+'\n',{flag:'wx',mode:0o600})
  try {
    run('niri',['validate','-c',temp])
    check(readFileSync(file,'utf8')===original,'Niri config changed during validation.')
    writeFileSync(file+'.before-workspace',original,{flag:'wx',mode:0o600})
    renameSync(temp,file)
  } finally { if (exists(temp)) unlinkSync(temp) }
}

function install(id,mode) {
  switch(id) {
    case 'opencode':
      run(bin('workspace-apps'),['--apply','--only',id])
      setOpenCode(mode)
      return 'Ready · workspace code'
    case 'hex':
      run(bin('workspace-apps'),['--apply','--only',id])
      if (mode) run('hex',['settings','apply','-'],JSON.stringify({shortcut_mode:mode===1?'hold':'toggle'}))
      return 'Ready · open Hex to choose a speech model'
    case 'darkline':
      run(bin('workspace-apps'),['--apply','--only',mode?'darkline-cli':'darkline'])
      return mode?'Ready · darkline --help':'Ready · workspace pdf FILE'
    case 'niri': addShortcuts(); return 'Shortcuts included · original saved alongside config'
    case 'blood': run(bin('with-blood'),[bin('build-blood-tools'),...(available('thorn')?['--stack']:[])]); return 'Built · open a new shell'
    case 'netwatch':
    case 'graft':
      if (!available(id==='netwatch'?'dotfiles-route':'graft')) run(bin('workspace-rust'),[id])
      return id==='netwatch'?'Ready · workspace route':'Ready · workspace graft'
    case 'daily': {
      const portable=process.platform==='linux' && !existsSync(join(homedir(),'.config/systemd/user/org.jonkpub.dev-stack.timer')) &&
        spawnSync('systemctl',['--user','show-environment'],{stdio:'ignore'}).status!==0
      run(bin('schedule-stack'),[mode?'--remove':'--apply',...(portable?['--portable']:[])])
      return mode?'Disabled':'Enabled'
    }
  }
}

export function applyIntegrations(picks) {
  const catalog=integrations()
  const seen=new Set()
  check(Array.isArray(picks) && picks.length>0 && picks.length<=catalog.length,'Invalid integration request')
  for (const {id,mode} of picks) {
    const item=catalog.find(entry=>entry.id===id)
    check(item?.enabled && !seen.has(id) && Number.isSafeInteger(mode) && mode>=0 &&
      mode<Math.max(1,item.modes.length),'Invalid or unavailable integration')
    seen.add(id)
  }
  const results=new Map()
  for (const {id,mode} of picks) {
    console.error('Setting up',id)
    try { results.set(id,{mode,result:install(id,mode)}) }
    catch (error) {
      console.error(error.message)
      results.set(id,{failed:true,result:'Setup failed. Check the terminal and retry.'})
    }
  }
  if (exists(local('SYSTEM_MAP.md'))?.isFile()) {
    try { run(bin('refresh-system-map'),['--apply']) }
    catch { console.error('Could not refresh the system map. Run bin/refresh-system-map --check.') }
  }
  return results
}
