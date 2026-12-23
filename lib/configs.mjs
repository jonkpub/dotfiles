// Only the local Blood planner supplies editable paths. Feed and Git data never do.
import {execFileSync,spawnSync} from 'node:child_process'
import {existsSync,lstatSync,realpathSync} from 'node:fs'
import {homedir} from 'node:os'
import {basename,join,relative} from 'node:path'
import {fileURLToPath} from 'node:url'
import {check} from './upstreams.mjs'

const root=fileURLToPath(new URL('..',import.meta.url))
const planner=join(root,'.build/workstation')
const plan=(...args)=>execFileSync(planner,args,{encoding:'utf8'}).trimEnd()

export function configs(home=homedir()) {
  const omarchy=existsSync('/usr/share/omarchy') ||
    process.env.PATH.split(':').some(dir=>existsSync(join(dir,'omarchy')))
  const profile=plan('profile',process.platform==='darwin'?'Darwin':'Linux',omarchy?'yes':'no')
  const rows=plan('links',profile).split('\n').slice(1)
  const entries=rows.map(row=>{
    const [proof,target,detail]=row.split('|')
    const path=join(home,target)
    const stat=lstatSync(path,{throwIfNoEntry:false})
    let badge=stat?'Local':'Unlinked'
    if (stat?.isSymbolicLink() && existsSync(path) && realpathSync(path)===join(root,proof)) badge='Linked'
    const key=basename(proof).replace(/^\./,'').split('.')[0].toLowerCase()
    const title=({gitconfig:'git',config:'atuin',conf:'broot','verbs':'broot-verbs'})[key] || key
    return {title,detail,proof,badge}
  })
  for (const [title,detail,proof] of [
    ['opencode','OpenCode terminal settings','config/desktop/opencode.json'],
    ['hex','Hex vocabulary','config/desktop/hex.txt'],
    ['niri','Niri shortcuts','config/desktop/niri.kdl']
  ]) {
    if (title!=='niri' || process.platform==='linux') entries.push({title,detail,proof,badge:'Optional'})
  }
  return entries
}

export function edit(name) {
  const entry=configs().find(file=>file.title===name)
  check(entry,'Choose a name from bin/workspace configs')
  const file=join(root,entry.proof)
  check(relative(root,file)===entry.proof && lstatSync(file).isFile() && realpathSync(file)===file,
    'Refusing a redirected or missing configuration')
  if (!process.stdin.isTTY && !process.env.VISUAL && !process.env.EDITOR) {
    const mac=process.platform==='darwin'
    const opened=spawnSync(mac?'open':'xdg-open',mac?['-t',file]:[file],{stdio:'inherit'})
    check(opened.status===0,'No desktop editor available. Set VISUAL or EDITOR.')
    return
  }
  // Split editor flags without evaluating shell syntax. The filename is one argument.
  const result=spawnSync('/bin/zsh',['-fc',
    'editor=${VISUAL:-${EDITOR:-vi}}; args=( "${(@Q)${(z)editor}}" ); exec "${args[@]}" "$1"',
    'workspace',file],{stdio:'inherit'})
  check(result.status===0,'Editor failed. Set VISUAL or EDITOR.')
}
