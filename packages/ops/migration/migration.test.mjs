import test from 'node:test';
import assert from 'node:assert/strict';
const initial = () => ({ version: 1, rows: [{ id: 1, name: 'Ada' }] });
function transaction(state, commit) {
  const next = structuredClone(state);
  next.version = 2;
  next.rows.forEach(row => { row.displayName = row.name; });
  return commit ? next : state;
}
test('abort, commit and restore have distinct results', () => {
  const before = initial();
  assert.deepEqual(transaction(before, false), before);
  const committed = transaction(before, true);
  assert.equal(committed.version, 2);
  assert.equal(committed.rows[0].displayName, 'Ada');
  // Aborting a later transaction cannot undo the previously committed state.
  assert.deepEqual(transaction(committed, false), committed);
  const restored = structuredClone(before);
  assert.deepEqual(restored, before);
  assert.notDeepEqual(restored, committed);
});
