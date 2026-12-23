import test from 'node:test'
import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {audit} from '../core/policy.mjs'

test('all Blood profiles pass the confined audit', () => {
  const report = JSON.parse(execFileSync('bin/dev-stack', ['doctor', '--json']))
  assert.deepEqual(report.conflicts, [])
  assert.ok(report.available.includes('node'))
})

test('unsafe, duplicate and desktop-owned targets are reported', async () => {
  const links = ['AGENTS.md', 'AGENTS.md', '../escape', '.config/starship.toml']
    .map(target => ({source: 'example', target}))
  const result = await audit({profiles: [{name: 'omarchy', links}], tools: []})
  assert.deepEqual(result.conflicts, [
    'duplicate target AGENTS.md', 'unsafe path in omarchy',
    'user-owned target .config/starship.toml'
  ])
})

test('Blood encodes exchange paths without changing their content', () => {
  const root = '/tmp/quoted "folder"\\example'
  const result = execFileSync('.build/workstation', ['exchange-json', 'staging', root, 'ready'])
  assert.deepEqual(JSON.parse(result), {kind: 'staging', root, state: 'ready', synchronized: false})
})
