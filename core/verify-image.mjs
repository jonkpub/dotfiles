// Verify the one-file scratch image before replacing the last local archive.
import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {createHash} from 'node:crypto'
import {readFileSync} from 'node:fs'

const [, , archive, executable] = process.argv
const read = name => execFileSync('tar', ['-xOf', archive, name], {maxBuffer: 32 << 20})
function blob({digest, size}) {
  assert.match(digest, /^sha256:[0-9a-f]{64}$/)
  const data = read('blobs/' + digest.replace(':', '/'))
  assert.equal(data.length, size)
  assert.equal('sha256:' + createHash('sha256').update(data).digest('hex'), digest)
  return data
}

const {manifests} = JSON.parse(read('index.json'))
assert.equal(manifests.length, 1)
const {config, layers} = JSON.parse(blob(manifests[0]))
assert.equal(layers.length, 1)
const image = JSON.parse(blob(config))
assert.equal(image.os, 'linux')
assert.equal(image.architecture, 'amd64')
assert.deepEqual(image.config.Entrypoint, ['/workstation'])
const input = blob(layers[0])
assert.equal(execFileSync('tar', ['-tf', '-'], {input}).toString(), 'workstation\n')
assert.deepEqual(execFileSync('tar', ['-xOf', '-', 'workstation'], {input, maxBuffer: 32 << 20}),
  readFileSync(executable))
