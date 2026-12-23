import test from 'node:test'
import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {mkdtempSync,rmSync,writeFileSync,copyFileSync,existsSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {inventory} from '../lib/toolchain.mjs'

function fixture(t) {
  const dir=mkdtempSync(join(tmpdir(),'tools-'))
  t.after(()=>rmSync(dir,{recursive:true,force:true}))
  copyFileSync('profiles/common/blood.sh',join(dir,'blood.sh'))
  const script=(name,src)=>writeFileSync(join(dir,name),'#!/bin/sh\n'+src+'\n',{mode:0o755})
  return {dir,script,env:{...process.env,HOME:dir,PATH:dir+':/usr/bin:/bin',BLOOD_SHIM_OFF:'0'}}
}

test('an inventory keeps toolchain pins, installed binaries and tap metadata separate',()=>{
  const [blood,thorn,missing]=inventory([{name:'blood'},{name:'thorn'},{name:'bjq'}],[
    {name:'blood',release:'0.0.21'},{name:'homebrew-tap',releases:{blood:'0.0.19',thorn:'0.3.13'}}])
  assert.equal(blood.pinned,'0.0.20')
  assert.equal(blood.release,'0.0.21')
  assert.equal(blood.formula,'0.0.19')
  assert.equal(thorn.pinned,'0.3.12')
  assert.equal(missing.replacement,'jq')
  assert.equal(missing.status,'Missing')
})

test('Brew preview is read-only and apply runs only the supplemental bundle',t=>{
  const {dir,script,env}=fixture(t)
  const record=join(dir,'invoked')
  script('brew','printf "%s\\n" "$@" > "$HOME/invoked"')
  const plan=apply=>JSON.parse(execFileSync(process.execPath,['bin/dev-stack','provision','--json',...apply],{env}))
  assert.equal(plan([]).applied,false)
  assert.equal(existsSync(record),false)
  const result=plan(['--apply'])
  assert.equal(result.applied,true)
  assert.deepEqual(result.command.slice(0,5),['brew','bundle','install','--no-upgrade','--file'])
  assert.match(result.command.at(-1),/Brewfile[.]anomaly$/)
  assert.ok(existsSync(record))
})

for (const shell of ['bash','zsh']) test(shell+' prefers compatible Blood commands and preserves overrides',t=>{
  const {dir,script,env}=fixture(t)
  script('bgrep','echo 2:beta')
  script('bjq','echo wrong')
  script('bdiff','exit 0')
  script('bsort','printf "2\\n10\\n"')
  const run=(interactive,off)=>execFileSync(shell,[...(shell==='bash'?['--norc']:['-f']),interactive?'-ic':'-c',
    'alias sort=custom; . "$HOME/blood.sh" "$HOME"; alias rg; alias jq; alias diff; alias sort; true'],
    {env:{...env,BLOOD_SHIM_OFF:off},cwd:dir,encoding:'utf8',stdio:['ignore','pipe','ignore']})
  const active=run(true,'0')
  assert.match(active,/bgrep/)
  assert.match(active,/custom/)
  assert.doesNotMatch(active,/bjq|bsort|bdiff/)
  assert.doesNotMatch(run(true,'1'),/bgrep/)
  assert.doesNotMatch(run(false,'0'),/bgrep/)
})
