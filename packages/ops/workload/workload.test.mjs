import test from 'node:test';
import assert from 'node:assert/strict';

function deployment(pod, objects) {
  let current = pod;
  for (const kind of ['ReplicaSet', 'Deployment']) {
    const ref = current.owner;
    if (!ref || ref.kind !== kind) return null;
    current = objects.find(o => o.cluster === current.cluster && o.namespace === current.namespace &&
      ['kind', 'uid', 'name'].every(field => o[field] === ref[field]));
    if (!current) return null;
  }
  return `${current.cluster}/${current.namespace}/${current.uid}`;
}
function coverage(ok, complete, rows) {
  return !ok || !complete ? 'inconclusive' : rows.length ? 'observed' : 'empty';
}
function image(candidate, actual) {
  return candidate.digest && actual.digest ? (candidate.digest === actual.digest ? 'match' : 'different') : 'inconclusive';
}
const objects = [
  { cluster:'c1', namespace:'a', kind:'ReplicaSet', name:'rs', uid:'r1', owner:{kind:'Deployment',name:'web',uid:'d1'} },
  { cluster:'c1', namespace:'a', kind:'Deployment', name:'web', uid:'d1' },
  { cluster:'c1', namespace:'b', kind:'ReplicaSet', name:'rs', uid:'r2', owner:{kind:'Deployment',name:'web',uid:'d2'} },
  { cluster:'c1', namespace:'b', kind:'Deployment', name:'web', uid:'d2' }
];
const pod = (namespace, uid) => ({cluster:'c1', namespace, owner:{kind:'ReplicaSet',name:'rs',uid}});
test('owner identity survives name collisions and refuses missing chains', () => {
  assert.equal(deployment(pod('a','r1'), objects), 'c1/a/d1');
  assert.equal(deployment(pod('b','r2'), objects), 'c1/b/d2');
  assert.equal(deployment(pod('a','old'), objects), null);
  assert.equal(deployment({ ...pod('a','r1'), cluster:'c2' }, objects), null);
  assert.equal(deployment(pod('a','r1'), objects.filter(x => x.uid !== 'd1')), null);
});
test('coverage and image controls', () => {
  assert.equal(coverage(true,true,[]), 'empty');
  assert.equal(coverage(true,false,[]), 'inconclusive');
  assert.equal(coverage(false,true,[]), 'inconclusive');
  assert.equal(image({tag:'stable'}, {tag:'stable'}), 'inconclusive');
  assert.equal(image({digest:'sha256:a'}, {digest:'sha256:b'}), 'different');
  assert.equal(image({digest:'sha256:a'}, {digest:'sha256:a'}), 'match');
});
