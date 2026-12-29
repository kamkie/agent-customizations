import assert from 'node:assert/strict'
import test from 'node:test'

// Self-contained excerpts for one synthetic GET. Use the project's own
// generator and runtime for a real operation.
const first = {
  responses: {'200': {description: 'Catalog item', content: {'application/json': {}}}},
}
const next = {
  parameters: [{in: 'header', name: 'If-None-Match', required: false, schema: {type: 'string'}}],
  responses: {...first.responses, '304': {description: 'Not modified'}},
}
const pinned = {validator: 'absent', statuses: ['200']}

function generate(operation) {
  const header = operation.parameters?.find(p =>
    p.in === 'header' && p.name.toLowerCase() === 'if-none-match')
  return {
    validator: header ? (header.required ? 'required' : 'optional') : 'absent',
    statuses: Object.keys(operation.responses).sort(),
  }
}

function checkFresh(view, operation) {
  assert.deepEqual(view, generate(operation), 'stale client view')
}

// A new 200 replaces the cached value. A 304 has no payload to parse.
function read(response, previous) {
  if (response.status === 200) return JSON.parse(response.body)
  if (response.status === 304 && previous !== undefined) return previous
  throw new Error('No usable representation')
}

test('the pinned consumer exposes both header and status drift before regeneration', () => {
  checkFresh(pinned, first)
  for (const operation of [
    {...first, parameters: next.parameters},
    {responses: next.responses},
    next,
  ]) {
    assert.throws(() => checkFresh(pinned, operation), /stale client view/)
  }
  const refreshed = generate(next)
  assert.deepEqual(refreshed, {validator: 'optional', statuses: ['200', '304']})
  checkFresh(refreshed, next)
  checkFresh(refreshed, {...next, description: 'Description only'})
  const required = {...next, parameters: [{...next.parameters[0], required: true}]}
  assert.throws(() => checkFresh(refreshed, required), /stale client view/)
})

test('a current view can coexist with a client that mishandles an empty response', () => {
  checkFresh({validator: 'optional', statuses: ['200', '304']}, next)
  const previous = read({status: 200, body: '{"label":"Blue"}'})
  const unchanged = {status: 304, body: ''}
  const alwaysParse = response => JSON.parse(response.body)
  assert.throws(() => alwaysParse(unchanged), SyntaxError)
  assert.equal(read(unchanged, previous), previous)
  assert.throws(() => read(unchanged), /No usable representation/)
  assert.equal(read({status: 200, body: '{"label":"Green"}'}, previous).label, 'Green')
})
