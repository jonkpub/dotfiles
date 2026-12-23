import test from 'node:test'
import assert from 'node:assert/strict'
import {mkdtempSync, mkdirSync, rmSync, writeFileSync, readFileSync, existsSync, symlinkSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join,dirname} from 'node:path'
import {monitor} from '../lib/monitor.mjs'
import {git,names} from '../lib/upstreams.mjs'

function commit(repo, file, text) {
  mkdirSync(dirname(join(repo,file)),{recursive:true})
  writeFileSync(join(repo,file),text)
  git(repo,'init','-q')
  git(repo,'add',file)
  git(repo,'-c','user.name=fixture','-c','user.email=test@example.invalid','commit','-qm','fixture')
}
function setup(t) {
  const home = mkdtempSync(join(tmpdir(),'monitor-'))
  t.after(()=>rmSync(home,{recursive:true,force:true}))
  const repo = name => join(home,name)
  for (const name of names) commit(repo(name),'README.md','baseline\n')
  const options = {now:Date.now(),fetch:(_,name)=>({repo:repo(name),sha:git(repo(name),'rev-parse','HEAD').trim()})}
  return {home,repo,options,run:(cmd,...args)=>monitor(home,cmd,args,options)}
}

test('cross-project cursors, real Blood matching, replay and failure recovery', t=>{
  const {repo,run,options,home} = setup(t)
  const ids = ['one','two'].map(name=>{
    const path = repo(name)
    commit(path,'src/list.rs','fn visible_rows() {}')
    commit(path,'.agents/upstream.toml',`version = 1
[[watch]]
id="variable"
implementation="src/list.rs"
upstream="rune"
keywords=["variable height"]
reason="Custom virtualization"
review_when="Check focus"`)
    assert.equal(run('enroll',path).applied,false)
    assert.equal(run('projects').projects.length,name==='one'?0:1)
    return run('enroll',path,'--apply').id
  })
  assert.equal(run('sync').findings.length,0)
  commit(repo('blood'),'README.md','variable height')
  commit(repo('rune'),'README.md','baseline\nnot relevant\nVariable height\n')
  const first = run('scan',ids[0]).findings
  assert.equal(first.length,1)
  assert.match(first[0].evidence,/rune\/blob\/[a-f0-9]{40}\/README.md#L3$/)
  const both = run('sync').findings
  assert.equal(both.length,2)
  assert.deepEqual(run('sync').findings,both)
  run('dismiss',both[0].id)
  run('defer',both[1].id,'1')
  commit(repo('rune'),'other.md','something else')
  assert.equal(run('sync').findings.length,0)
  options.now+=86400001
  const fetch = options.fetch
  options.fetch=()=>{throw new Error('offline')}
  const failed = run('sync')
  assert.equal(failed.stale,true)
  assert.equal(failed.findings[0].id,both[1].id)
  options.fetch=fetch
  assert.equal(run('sync').stale,false)
  assert.ok(existsSync(join(home,'.local/share/dev-stack/summary')))
  for (const name of ['one','two']) assert.equal(git(repo(name),'status','--porcelain'),'')
  run('unenroll',ids[0],'--apply')
  assert.equal(run('projects').projects.length,1)
})

test('automatic references exclude symlinks and detect qualified API names',t=>{
  const {run,repo}=setup(t)
  const project=repo('tools')
  commit(project,'main.blood','let arg = std.os.args()')
  symlinkSync('main.blood',join(project,'alias.blood'))
  git(project,'add','alias.blood')
  assert.equal(run('enroll',project,'--apply').references,1)
  run('sync')
  commit(repo('blood'),'notes.md','Use std.os.args()')
  const r=run('sync')
  assert.equal(r.findings[0].implementation,'main.blood')
  assert.equal(r.findings[0].symbol,'std.os.args')
})

test('skill revisions require exact approval, support rollback and reject tampering',t=>{
  const {home,repo,run}=setup(t)
  const skill='skills/blood/SKILL.md'
  const link=join(home,'.agents',skill)
  commit(repo('blood'),skill,'first')
  const first=run('sync').sources[0]
  assert.equal(first.pending,true)
  assert.equal(existsSync(link),false)
  assert.throws(()=>run('approve','blood','latest'))
  run('approve','blood',first.sha)
  commit(repo('blood'),skill,'second')
  const second=run('sync').sources[0]
  assert.equal(readFileSync(link,'utf8'),'first')
  run('approve','blood',second.sha)
  assert.equal(readFileSync(link,'utf8'),'second')
  run('rollback','blood',first.sha)
  assert.equal(readFileSync(link,'utf8'),'first')
  writeFileSync(join(second.snapshot,skill),'modified')
  assert.throws(()=>run('approve','blood',second.sha),/Modified snapshot/)
})

test('show real revisions and scan locations without storing local lines',t=>{
  const {home,repo,run}=setup(t)
  const project=repo('editor')
  commit(project,'main.blood','// ui.run()\nlet localOnly = ui.run(state)\n')
  run('enroll',project,'--apply')
  commit(repo('blood'),'api.blood','ui.run(a)\n')
  const before=run('sync').sources[0].sha
  commit(repo('blood'),'api.blood','ui.run(b)\n')
  const [edit]=run('sync').findings
  assert.equal(edit.localLine,2)
  assert.equal(edit.before,before)
  assert.deepEqual(edit.change,{path:'api.blood',line:1,kind:'Edited line',revision:edit.sha,
    old:'ui.run(a)',next:'ui.run(b)'})
  assert.ok(!readFileSync(join(home,'.local/share/dev-stack/monitor.db')).includes('localOnly'))
  run('resolve',edit.id)
  commit(repo('blood'),'api.blood','ui.runner(b)\n')
  const [removed]=run('sync').findings
  assert.equal(removed.change.kind,'Removed line')
  assert.equal(removed.change.next,'ui.runner(b)')
  assert.ok(removed.evidence.endsWith('/'+edit.sha+'/api.blood#L1'))
  run('resolve',removed.id)
  commit(repo('blood'),'api.blood','ui.Run(b)\n')
  assert.deepEqual(run('sync').findings,[])
})

test('save dashboard decisions atomically and reject stale or invalid actions',t=>{
  const {repo,run,options}=setup(t)
  commit(repo('editor'),'main.blood','ui.run() ui.Theme.dark() std.os.args()')
  run('enroll',repo('editor'),'--apply')
  run('sync')
  commit(repo('blood'),'notes.md','ui.run() ui.Theme.dark() std.os.args()')
  const [a,b,c]=run('sync').findings
  const resolve={id:a.id,action:'resolve'}
  run('dismiss',b.id)
  assert.throws(()=>run('review',resolve,{id:b.id,action:'defer'}),/outdated/)
  assert.equal(run('explain',a.id).state,'open')
  assert.throws(()=>run('review',resolve,resolve),/Invalid/)
  assert.throws(()=>run('review',{id:c.id,action:'sync'}),/Invalid/)
  assert.deepEqual(run('review',resolve,{id:c.id,action:'defer'}),{saved:2})
  assert.equal(run('explain',a.id).state,'resolved')
  assert.equal(run('explain',c.id).until,options.now+7*86400000)
  assert.equal(run('status').findings.length,0)
  options.now+=7*86400000
  assert.equal(run('status').findings[0].id,c.id)
})

test('a deleted file links to the old revision and legacy findings still render',async t=>{
  const {repo,run}=setup(t)
  const {snapshot}=await import('../lib/dashboard.mjs')
  commit(repo('editor'),'src/main.rs','rune::text("draft");')
  run('enroll',repo('editor'),'--apply')
  const upstream=repo('rune')
  commit(upstream,'src/old.rs','rune::text("before");')
  const before=run('sync').sources.find(s=>s.name==='rune').sha
  git(upstream,'rm','src/old.rs')
  commit(upstream,'README.md','updated')
  const data=run('sync')
  const view=snapshot(data,[])
  assert.equal(view.findings[0].file,'src/main.rs:1')
  assert.equal(view.findings[0].old,'rune::text("before");')
  assert.equal(view.findings[0].next,'')
  assert.ok(view.findings[0].evidence.endsWith('/'+before+'/src/old.rs#L1'))
  delete data.findings[0].change
  delete data.findings[0].localLine
  const legacy=snapshot(data,[]).findings[0]
  assert.equal(legacy.path,legacy.evidence)
  assert.equal(legacy.local,'src/main.rs')
})

test('opt-in files stay scoped, respect ignores and refresh pending locations',t=>{
  const {repo,run}=setup(t)
  const local=repo('editor')
  commit(local,'README.md','demo')
  writeFileSync(join(local,'new.blood'),'ui.run()')
  writeFileSync(join(local,'other.blood'),'ui.ignore()')
  symlinkSync('new.blood',join(local,'link.blood'))
  assert.equal(run('enroll',local).references,0)
  for (const file of ['link.blood','../other.blood','*.blood','missing.blood','README.md']) {
    assert.throws(()=>run('enroll',local,'--apply',[file]))
  }
  assert.equal(run('enroll',local,undefined,['new.blood']).references,1)
  assert.equal(run('projects').projects.length,0)
  writeFileSync(join(local,".gitignore"),"new.blood\n")
  assert.throws(()=>run("enroll",local,undefined,["new.blood"]),/non-ignored/)
  writeFileSync(join(local,".gitignore"),"")
  run('enroll',local,'--apply',['new.blood'])
  run('sync')
  commit(repo('blood'),'notes.md','ui.run() and ui.ignore()')
  const [f]=run('sync').findings
  assert.equal(f.symbol,'ui.run')
  writeFileSync(join(local,'.gitignore'),'new.blood\n')
  assert.equal(run('sync').findings.length,0)
  writeFileSync(join(local,'.gitignore'),'')
  commit(local,'new.blood','// moved\nui.run()')
  const [updated]=run('sync').findings
  assert.equal(updated.id,f.id)
  assert.equal(updated.localLine,2)
})

test('first-parent history leaves decisions intact and the cursor at the tip',t=>{
  const {repo,run,home}=setup(t)
  commit(repo('editor'),'app.blood','ui.run() ui.open()')
  commit(repo('blood'),'notes.md','ui.run()')
  const {id}=run('enroll',repo('editor'),'--apply')
  const source=run('sync').sources[0]
  git(home,'clone','--bare',repo('blood'),join(home,'.local/share/dev-stack/blood.git'))
  assert.throws(()=>run('history',id,'blood','101'),/100 commits/)
  assert.throws(()=>run('history',id,'blood','2'),/Not enough/)
  const result=run('history',id,'blood','1')
  assert.equal(result.sha,source.sha)
  assert.equal(result.added,1)
  const [first]=run('opportunities').findings
  run('dismiss',first.id)
  assert.equal(run('history',id,'blood','1').added,0)
  assert.equal(run('sync').findings.length,0)
  commit(repo('blood'),'notes.md','ui.run()\nui.open()')
  const [next]=run('sync').findings
  assert.equal(next.before,source.sha)
  assert.equal(next.symbol,'ui.open')
})

test('manual watches follow moved symbols in explicitly included source files',t=>{
  const {repo,run,home}=setup(t)
  const root=repo('viewer')
  commit(root,'README.md','viewer')
  writeFileSync(join(root,'view.blood'),'ui.Window.open()')
  const {id}=run('enroll',root,'--apply',['view.blood'])
  const dir=join(home,'.local/share/dev-stack/watches')
  mkdirSync(dir)
  writeFileSync(join(dir,id+'.toml'),`version = 1
[[watch]]
id="restore"
implementation="view.blood"
symbol="ui.Window.open"
upstream="blood"
keywords=["window restored"]
reason="Native window"
review_when="Try restoring the window"`)
  run('sync')
  commit(repo('blood'),'notes.md','Window restored')
  const [finding]=run('sync').findings
  assert.equal(finding.localLine,1)
  writeFileSync(join(root,'view.blood'),'// title\nui.Window.open()')
  assert.equal(run('sync').findings[0].localLine,2)
})

test('official branches, formula data and utility changes stay separate',async t=>{
  const {run,repo}=setup(t)
  const {latestTag}=await import('../lib/upstreams.mjs')
  assert.equal(latestTag('a\trefs/tags/v0.3.9\nb\trefs/tags/v0.3.13\nc\trefs/tags/v9.0.0-rc1'),'0.3.13')
  assert.equal(latestTag('a\trefs/tags/toolchain-blood-0.0.2'),null)
  commit(repo('homebrew-tap'),'bgrep.rb','raise "never execute"\n  version "0.1.9"\n')
  commit(repo('homebrew-tap'),'bogus.rb','version "hello"')
  const initial=run('sync')
  const tap=initial.sources.find(s=>s.name==='homebrew-tap')
  assert.equal(tap.branch,'master')
  assert.deepEqual(tap.releases,{bgrep:'0.1.9'})
  assert.equal(initial.sources.find(s=>s.name==='anomaly-rune-ui').branch,'main')
  commit(repo('blood'),'apps/bgrep/main.blood','// revised')
  assert.deepEqual(run('sync').sources[0].changedApps,['bgrep'])
  commit(repo('homebrew-tap'),'bgrep.rb','  version "0.2.0"')
  assert.equal(run('sync').sources.find(s=>s.name==='homebrew-tap').releases.bgrep,'0.2.0')
})

test('feed separates the watch action, local context and upstream quotation',async ()=>{
  const {snapshot}=await import('../lib/dashboard.mjs')
  const base={name:'editor',implementation:'app.blood',symbol:'ui.run',source:'blood',keyword:'restore',
    before:'a',sha:'b',reason:'The app restores the window.',review:'Restore the editor. Verify keyboard focus.'}
  const raw='test "a restored window has focus" {'
  const data={sources:[],projects:[],findings:[
    {...base,id:'routine',automatic:true,review:'Inspect the example.',change:{kind:'Added line',next:'ui.run()'}},
    {...base,id:'watch',automatic:false,localLine:18,change:{kind:'Test change',next:raw}},
    {...base,id:'docs',automatic:false,review:'Check the limit.',change:{kind:'Documentation',next:'- `depth` defaults to 256. More text'}}
  ]}
  const [watch,docs,example]=snapshot(data,[]).findings
  assert.equal(watch.id,'watch')
  assert.equal(watch.headline,'Restore the editor')
  assert.equal(watch.review,'Verify keyboard focus.')
  assert.equal(watch.local,'app.blood:18')
  assert.equal(watch.summary,'“a restored window has focus”')
  assert.equal(watch.next,raw)
  assert.equal(docs.summary,'depth defaults to 256.')
  assert.equal(example.watched,false)
  assert.equal(example.summary,'ui.run()')
})
