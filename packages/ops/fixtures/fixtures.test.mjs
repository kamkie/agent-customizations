import test from 'node:test';
import assert from 'node:assert/strict';
const fresh = () => ({ items: [] });
const write = s => s.items.push('one');
const empty = s => s.items.length === 0;
test('fresh fixture is independent of test order', () => {
  for (const order of [[write, empty], [empty, write]]) {
    const results = order.map(action => action(fresh()));
    assert.equal(results[order.indexOf(empty)], true);
  }
});
test('shared mutable state is a negative control', () => {
  const shared = fresh();
  write(shared);
  assert.equal(empty(shared), false);
  assert.equal(empty(fresh()), true);
});
