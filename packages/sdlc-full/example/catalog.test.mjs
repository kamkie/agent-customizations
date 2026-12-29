import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import test from 'node:test'
import {nextPage, readCatalog} from './catalog.mjs'

const record = JSON.parse(readFileSync(new URL('./record.json', import.meta.url)))
const initial = 'language=pl&sort=name&sort=id&page=1'
const pageOnly = () => new URLSearchParams({page: 2})

function navigate(api, query = initial) {
  const current = new URLSearchParams(query)
  const {history, wire} = nextPage(current, 2, api === 2)
  assert.equal(current.toString(), query)
  assert.equal(history.toString(), query.replace('page=1', 'page=2'))
  return readCatalog(wire, api)
}

const replay = {
  baseline: () => readCatalog(pageOnly(), 1),
  mixed: () => readCatalog(pageOnly(), 2),
  recover: () => navigate(1),
  tie: () => navigate(2),
  all: () => navigate(2, 'sort=name&sort=id&page=1'),
  bad: () => readCatalog(new URLSearchParams('page=0'), 2),
}

test('every promised case has a replay', () => {
  assert.deepEqual(record.cases.map(c => c.id).sort(), Object.keys(replay).sort())
})
for (const c of record.cases) {
  test(c.id, () => {
    const actual = replay[c.id]()
    assert.equal(actual, c.expected)
    assert.equal(actual, record.evidence.find(run => run.case === c.id).actual)
  })
}

test('flattening loses the first sort and sending both to API 1 breaks rollback', () => {
  const current = new URLSearchParams(initial)
  const flattened = new URLSearchParams(Object.fromEntries(current))
  assert.equal(readCatalog(flattened, 2), '200 pl id 1')
  assert.equal(readCatalog(current, 1), '400')
})

test('secondary keys other than id and query encoding survive navigation', () => {
  assert.equal(navigate(2, 'q=a%26b&sort=name&sort=date&page=1'), '200 * name,date 2')
  assert.equal(navigate(1, 'q=a%26b&page=1'), '200 * - 2')
})

test('both readers reject missing or malformed pages', () => {
  for (const version of [1, 2]) {
    for (const query of ['', 'page=-1', 'page=abc', 'page=0', 'page=1.5']) {
      assert.equal(readCatalog(new URLSearchParams(query), version), '400')
    }
  }
})
