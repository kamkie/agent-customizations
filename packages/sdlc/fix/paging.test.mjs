import assert from 'node:assert/strict'
import test from 'node:test'

function changePage(query, page) {
  const next = new URLSearchParams(query)
  next.set('page', page)
  return next
}

const example = 'language=pl&sort=name&sort=id&page=1'

test('two plausible rebuilds lose part of the selection', () => {
  const current = new URLSearchParams(example)
  const pageOnly = new URLSearchParams({page: 2})
  assert.equal(pageOnly.has('language'), false)
  const flattened = new URLSearchParams({...Object.fromEntries(current), page: 2})
  assert.deepEqual(flattened.getAll('sort'), ['id'])
})

test('the next page preserves the filters, sort order and history entry', () => {
  const current = new URLSearchParams(example)
  const next = changePage(current, 2)
  assert.equal(next.get('page'), '2')
  assert.equal(next.get('language'), 'pl')
  assert.deepEqual(next.getAll('sort'), ['name', 'id'])
  assert.equal(current.toString(), example)
})

test('a first navigation adds a page without introducing a language', () => {
  const next = changePage(new URLSearchParams({q: 'a+b & c'}), 2)
  assert.deepEqual([...next], [['q', 'a+b & c'], ['page', '2']])
})
