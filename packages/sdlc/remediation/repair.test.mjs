import assert from 'node:assert/strict'
import test from 'node:test'

// One invented advisory. These exact builds are the entire fixture universe.
// The inputs stand for the package manager's selections and inventory reports.
const verifiedBuilds = new Set(['2.0', '1.0-vendor.4'])

function outstanding(paths, observations) {
  return paths.filter(path => {
    const matches = observations.filter(item => item.path === path)
    if (matches.length !== 1) return true
    const copy = matches[0]
    return !copy.behaviorPassed || !verifiedBuilds.has(copy.selected)
  })
}

function observed(path, selected, extra = {}) {
  return {path, selected, behaviorPassed: true, ...extra}
}

test('npm: a nested copy survives a direct upgrade', () => {
  const paths = ['node_modules/example', 'node_modules/tool/node_modules/example']
  const direct = observed(paths[0], '2.0')
  const nested = observed(paths[1], '1.0')
  assert.deepEqual(outstanding(paths, [direct, nested]), [paths[1]])
  assert.deepEqual(outstanding(paths, [direct]), [paths[1]])
  assert.deepEqual(outstanding(paths, [direct, observed(paths[1], '2.0')]), [])
})

test('npm: vendor confirmation covers one build, with behavior still to verify', () => {
  const path = 'node_modules/example'
  const backport = observed(path, '1.0-vendor.4')
  assert.deepEqual(outstanding([path], [observed(path, '1.0-vendor.3')]), [path])
  assert.deepEqual(outstanding([path], [{...backport, behaviorPassed: false}]), [path])
  assert.deepEqual(outstanding([path], [backport]), [])
})

test('npm: a fixed build tool and an affected bundled runtime can coexist', () => {
  const build = 'builder/node_modules/example'
  const runtime = 'image/app/bundle'
  const result = [observed(build, '2.0'), observed(runtime, '1.0')]
  assert.deepEqual(outstanding([build], result), [])
  assert.deepEqual(outstanding([build, runtime], result), [runtime])
})

test('Gradle: the selected platform version matters more than a requested preference', () => {
  const path = ':api:runtimeClasspath'
  const pinned = observed(path, '1.0', {preferred: '2.0', reason: 'strict platform constraint'})
  assert.deepEqual(outstanding([path], [pinned]), [path])
  assert.deepEqual(outstanding([path], [observed(path, '2.0')]), [])
})

test('Gradle: mitigation while awaiting a compatible release leaves the finding open', () => {
  const path = ':worker:runtimeClasspath'
  const mitigated = observed(path, '1.0', {mitigation: 'feature disabled', compatibleFix: null})
  assert.deepEqual(outstanding([path], [mitigated]), [path])
})

test('Gradle: compare inventory with the running artifact, including after rollback', () => {
  const path = 'service.jar'
  const old = observed(path, '1.0', {digest: 'old'})
  const rebuilt = observed(path, '2.0', {digest: 'new'})
  function forRelease(digest, inventory) {
    return outstanding([path], inventory.filter(row => row.digest === digest))
  }
  assert.deepEqual(forRelease('old', [rebuilt]), [path])
  assert.deepEqual(forRelease('new', [old, rebuilt]), [])
  assert.deepEqual(forRelease('old', [old, rebuilt]), [path])
})
