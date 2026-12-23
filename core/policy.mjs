import {Host, Runtime} from 'psychoscript'

// Only normalized plan records enter the interpreter. No filesystem or process hooks.
const rules = `
const {profiles, tools} = await snapshot()
const conflicts = []
for (const profile of profiles) {
  const used = []
  for (const row of profile.links) {
    const {source, target} = row
    for (const path of [source, target]) {
      if (path.split('/').some(x => !x || x === '.' || x === '..')) {
        conflicts.push('unsafe path in ' + profile.name)
      }
    }
    if (used.includes(target)) conflicts.push('duplicate target ' + target)
    used.push(target)
    if (target === '.gitconfig' || target === '.bashrc' ||
        (profile.name === 'omarchy' && (target.startsWith('.zsh') ||
         target.startsWith('.config/hypr/') || target === '.config/starship.toml'))) {
      conflicts.push('user-owned target ' + target)
    }
  }
  if (!used.includes('AGENTS.md')) conflicts.push('missing agent context in ' + profile.name)
}
return {conflicts, available: tools.filter(t => t.available).map(t => t.name),
        missing: tools.filter(t => !t.available).map(t => t.name)}
`

export async function audit(snapshot) {
  const runtime = Runtime.make({
    limits: {timeoutMs: 1000, maxOutputBytes: 8192},
    globals: () => ({snapshot: Host.fn(() => snapshot)})
  })
  const result = await runtime.execute(rules)
  if (!result.ok) throw new Error(result.error.message)
  return result.value
}
