// A recorded Pod → ReplicaSet → Deployment example for one observation window.
// Only these three namespaced kinds occur in the sample.
import assert from 'node:assert/strict'
import test from 'node:test'

const scope = {cluster: 'east', namespace: 'training'}
const ref = (kind, uid, name = uid) => ({kind, uid, name})
const sample = (self, owner) => ({
  ...scope, ...self, owners: owner ? [{...owner, controller: true}] : [],
})
const old = ref('Pod', 'pod-1', 'catalog')
const current = ref('Pod', 'pod-2', 'catalog')
const sibling = ref('Pod', 'pod-3')
const previous = ref('Deployment', 'd1', 'catalog')
const replacement = ref('Deployment', 'd2', 'catalog')
const first = ref('ReplicaSet', 'rs1')
const second = ref('ReplicaSet', 'rs2')
const history = [
  sample(old, first), sample(current, second), sample(sibling, second),
  sample(first, previous), sample(second, replacement), sample(previous), sample(replacement),
]
const warning = regarding => ({...scope, reason: 'FailedMount', regarding})

function deployment(event, objects) {
  let link = event.regarding
  for (const kind of ['Pod', 'ReplicaSet', 'Deployment']) {
    if (!link?.uid || link.kind !== kind) return null
    const object = objects.find(o => o.cluster === event.cluster && o.namespace === event.namespace &&
      o.uid === link.uid && o.kind === link.kind && o.name === link.name)
    if (!object) return null
    if (kind === 'Deployment') return object.uid
    link = object.owners.find(owner => owner.controller)
  }
}

function observations(events, objects, complete) {
  return {
    coverage: complete ? 'observed window' : 'collection gap',
    deployments: events.map(event => deployment(event, objects)),
  }
}

test('one reason, kind and namespace hides two workload identities', () => {
  const events = [old, current, sibling].map(warning)
  assert.equal(new Set(events.map(e => [e.reason, e.regarding.kind, e.namespace].join('/'))).size, 1)
  assert.deepEqual(observations(events, history, true).deployments, ['d1', 'd2', 'd2'])
})

test('partial ownership data leaves the affected chain unresolved', () => {
  const events = [warning(old), warning(current)]
  const partial = history.filter(o => o.uid !== first.uid)
  for (const substitute of [
    {...sample(first, previous), cluster: 'west'},
    {...sample(first, previous), namespace: 'elsewhere'},
    {...sample(first, previous), name: 'another'},
    {...sample(first, previous), kind: 'Pod'},
    {...sample(first, previous), owners: [previous]},
  ]) {
    const result = observations(events, [...partial, substitute], false)
    assert.deepEqual(result, {coverage: 'collection gap', deployments: [null, 'd2']})
  }
  assert.equal(deployment(warning({kind: 'Pod', name: 'catalog'}), history), null)
})

test('no events observed and unavailable evidence are different reports', () => {
  assert.deepEqual(observations([], history, true), {coverage: 'observed window', deployments: []})
  assert.deepEqual(observations([], history, false), {coverage: 'collection gap', deployments: []})
})
