import test from 'node:test'
import assert from 'node:assert/strict'
import {execFileSync,spawnSync} from 'node:child_process'
import {mkdtempSync,rmSync,mkdirSync,readdirSync,readFileSync,writeFileSync,symlinkSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join,resolve} from 'node:path'

function fixture(t) {
  const home=mkdtempSync(join(tmpdir(),'workspace-'))
  t.after(()=>rmSync(home,{recursive:true,force:true}))
  const env={...process.env,HOME:home,PATH:home+':'+process.env.PATH,VISUAL:'',EDITOR:''}
  const run=(...args)=>execFileSync('bin/workspace',args,{env,encoding:'utf8'})
  const script=(name,body)=>writeFileSync(join(home,name),'#!/bin/sh\n'+body+'\n',{mode:0o755})
  return {home,run,env,script}
}

test('setup and apps preview leave an empty home untouched and reject launcher conflicts',t=>{
  const {home,run,env}=fixture(t)
  assert.match(run('setup'),/Preview only/)
  assert.match(run('apps'),/OpenCode|opencode-v2/)
  assert.deepEqual(readdirSync(home),[])
  const dest=join(home,'.local/bin')
  mkdirSync(dest,{recursive:true})
  writeFileSync(join(dest,'workspace'),'mine')
  const r=spawnSync('bin/workspace',['setup','--apply'],{env,encoding:'utf8'})
  assert.notEqual(r.status,0)
  assert.match(r.stderr,/Refusing to replace/)
  assert.equal(readFileSync(join(dest,'workspace'),'utf8'),'mine')
})

test('configs follow active links and the editor takes one validated repo file',t=>{
  const {home,run,env,script}=fixture(t)
  const configs=()=>JSON.parse(run('configs','--json'))
  const source=resolve('profiles/common/tmux/.tmux.conf')
  const state=()=>configs().find(c=>c.title==='tmux').badge
  assert.equal(state(),'Unlinked')
  symlinkSync(source,join(home,'.tmux.conf'))
  assert.equal(state(),'Linked')
  assert.equal(new Set(configs().map(c=>c.title)).size,configs().length)
  script('view','printf "%s\\n" "$@"')
  env.VISUAL='view --flag "two words"'
  assert.equal(run('edit','tmux'),'--flag\ntwo words\n'+source+'\n')
  assert.notEqual(spawnSync('bin/workspace',['edit','../../other'],{env}).status,0)
})

test('desktop launchers pass literal arguments and isolate OpenCode settings',t=>{
  const {home,run,script}=fixture(t)
  script('opencode','echo "$OPENCODE_CLI_CONFIG_CONTENT"')
  assert.equal(JSON.parse(run('code')).animations,false)
  script('hex','echo "$*"')
  assert.equal(run('dictate'),'start\ndictation toggle\n')
  assert.match(run('vocabulary','--apply'),/vocabulary add PsychoScript/)
  script('graft','echo "$1"')
  assert.equal(run('graft').trim(),process.cwd())
  script('darkline-desktop','echo "$1"')
  const file=join(home,'a file.pdf')
  writeFileSync(file,'')
  assert.equal(run('pdf',file).trim(),file)
})

test('workspace keeps local files, while redirected targets remain conflicts',t=>{
  const {run,home,env}=fixture(t)
  const file=join(home,'.tmux.conf')
  writeFileSync(file,'mine')
  assert.match(run('setup'),/LOCAL .*preserving .*\.tmux\.conf/)
  assert.equal(readFileSync(file,'utf8'),'mine')
  symlinkSync(file,join(home,'AGENTS.md'))
  const result=spawnSync('bin/workspace',['setup'],{env,encoding:'utf8'})
  assert.notEqual(result.status,0)
  assert.match(result.stderr,/CONFLICT/)
})

test('bootstrap preview needs no git checkout or application runtime',t=>{
  const {env,home}=fixture(t)
  const text=execFileSync('bash',[resolve('bootstrap.sh'),'--preview'],{cwd:home,env,encoding:'utf8'})
  assert.match(text,/open Integrations/)
  assert.deepEqual(readdirSync(home),[])
})

test('integration requests validate the entire batch before any install and isolate editor settings',t=>{
  const {env,home,script,run}=fixture(t)
  const dir=join(home,'.local/share/workstation')
  mkdirSync(dir,{recursive:true})
  script('hex','echo "$*" > "$HOME/hex-call"; cat >> "$HOME/hex-call"')
  script('opencode','echo "$OPENCODE_CLI_CONFIG_CONTENT"')
  const apply=picks=>spawnSync(process.execPath,['--input-type=module','-e',
    "import {applyIntegrations} from './lib/integrations.mjs'; const r=applyIntegrations(JSON.parse(process.argv[1])); if([...r.values()].some(x=>x.failed))process.exitCode=1",
    JSON.stringify(picks)],{env,encoding:'utf8'})
  const hex={id:'hex',mode:2}
  for(const bad of [{id:'unknown',mode:0},{id:'transfuse',mode:0},{id:'bleed',mode:0},{id:'opencode',mode:10},hex,{id:'hex',mode:'0'}]) {
    assert.notEqual(apply([hex,bad]).status,0)
    assert.ok(!readdirSync(home).includes('hex-call'))
  }
  assert.equal(apply([hex]).status,0)
  assert.equal(readFileSync(join(home,'hex-call'),'utf8'),'settings apply -\n{"shortcut_mode":"toggle"}')
  assert.deepEqual(readdirSync(dir),[])
  assert.equal(apply([{id:'opencode',mode:1}]).status,0)
  assert.equal(JSON.parse(run('code')).theme.mode,'dark')
  assert.equal(apply([{id:'opencode',mode:0}]).status,0)
  assert.equal(JSON.parse(run('code')).theme,undefined)
})

test('Linux installer fetches only the requested app and rejects a corrupt download',
  {skip:process.platform!=='linux'},t=>{
    const {env,home,script}=fixture(t)
    script('curl','echo "$*" >> "$HOME/downloads"; while [ "$1" != -o ]; do shift; done; echo invalid > "$2"')
    const res=spawnSync('bin/workspace',['apps','--apply','--only','hex'],{
      env:{...env,PATH:home+':/usr/bin:/bin'},encoding:'utf8'})
    assert.notEqual(res.status,0)
    const downloads=readFileSync(join(home,'downloads'),'utf8')
    assert.match(downloads,/anomalyco\/hex\/releases/)
    assert.doesNotMatch(downloads,/opencode|darkline/)
    assert.deepEqual(readdirSync(join(home,'.local/bin')),[])
  })
