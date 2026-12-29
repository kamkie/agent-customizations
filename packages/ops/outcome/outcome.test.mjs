import test from 'node:test';
import assert from 'node:assert/strict';

// A deliberately small policy for a synthetic, comparable observation.
function assess(base, observed) {
  const valid = x => x.queryOk && x.complete && Number.isInteger(x.total) &&
    Number.isInteger(x.errors) && x.total >= 100 && x.errors >= 0 && x.errors <= x.total;
  if (!valid(base) || !valid(observed) ||
      ['query', 'filter', 'unit', 'duration'].some(k => base[k] !== observed[k])) return 'inconclusive';
  return observed.errors / observed.total <= 0.02 &&
    observed.errors / observed.total <= base.errors / base.total ? 'pass' : 'fail';
}
const base = { query: 'failed_requests', filter: 'service=a', unit: 'requests', duration: 60,
  queryOk: true, complete: true, total: 1000, errors: 20 };
const candidate = { ...base, errors: 15 };
test('comparable observations assess outcome independently of recovery', () => {
  assert.equal(assess(base, candidate), 'pass');
  const broken = { ...candidate, errors: 40 };
  assert.equal(assess(base, broken), 'fail');
  assert.equal(assess({ ...base, errors: 5 }, candidate), 'fail'); // below threshold but worse
  assert.equal(assess(base, { ...base, errors: 10 }), 'pass'); // observed rollback
  assert.equal(assess(base, { ...candidate, total: 100, errors: 2 }), 'pass');
  assert.equal(assess(base, broken), 'fail');
});
test('gaps and mismatches remain inconclusive', () => {
  for (const change of [{ queryOk: false }, { complete: false }, { total: 0, errors: 0 },
    { total: 99, errors: 0 },
    { filter: 'service=b' }, { duration: 30 }, { errors: -1 }, { total: 100, errors: 101 }]) {
    assert.equal(assess(base, { ...candidate, ...change }), 'inconclusive');
  }
});
