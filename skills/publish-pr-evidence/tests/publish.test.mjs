import test from 'node:test'
import assert from 'node:assert/strict'
import { publish } from '../scripts/publish.mjs'

const input = {
  url: 'https://github.com/example/project/pull/42', name: 'Visual changes',
  head: 'a'.repeat(40), base: 'b'.repeat(40), type: 'embedded_html',
  body: '<h1>Results</h1>', fallback: 'Checks passed'
}
const live = { state: 'open', base: { sha: input.base }, head: { sha: input.head } }
const path = 'repos/example/project/pulls/42'

test('writes by name and verifies the returned version by number', () => {
  for (const type of ['generic', 'embedded_html']) {
    const calls = []
    const result = publish({ ...input, type }, (method, endpoint, payload) => {
      calls.push([method, endpoint, payload])
      if (endpoint === path) return live
      if (method === 'PUT') return { number: 7 }
      return { artifact: { ...calls[1][2], number: 7, name: input.name } }
    })
    assert.deepEqual(calls[1], ['PUT', path + '/artifacts/Visual%20changes',
      { type, body: input.body, commit_oid: input.head }])
    assert.equal(calls[2][1], path + '/artifacts/7?per_page=1')
    assert.equal(result.artifact, input.url + '/artifacts/7')
  }
})

test('unavailable preview posts Markdown on the correct PR', () => {
  const result = publish(input, (method, endpoint, data) => {
    if (method === 'GET') return live
    if (method === 'PUT') throw Object.assign(new Error(), { status: 404 })
    assert.equal(endpoint, 'repos/example/project/issues/42/comments')
    assert.equal(data.body, '**Visual changes** · ' + input.head + '\n\nChecks passed')
    return { ...data, html_url: 'comment' }
  })
  assert.equal(result.comment, 'comment')
})

test('reports correctable errors before falling back', () => {
  for (const status of [409, 413, 415, 422]) {
    assert.throws(() => publish(input, method => {
      if (method === 'GET') return live
      assert.equal(method, 'PUT')
      throw Object.assign(new Error('Invalid report'), { status })
    }), /Invalid report/)
  }
})

test('preserves the fallback URL if the PR moves after posting', () => {
  let posted = false
  assert.throws(() => publish({ ...input, fallback: 'One\r\nTwo' }, (method, _, data) => {
    if (method === 'GET') return posted ? { ...live, head: { sha: 'new' } } : live
    if (method === 'PUT') throw Object.assign(new Error(), { status: 404 })
    posted = true
    return { body: data.body.replaceAll('\r\n', '\n'), html_url: input.url + '#issuecomment-1' }
  }), /Comment posted at .*#issuecomment-1.*range changed/)
})

test('fallback folds supporting sections under the conclusion', () => {
  const report = 'Pass with one gap\n\n## Checks\n\nMobile skipped'
  publish({ ...input, type: 'generic', body: report, fallback: report }, (method, _, data) => {
    if (method === 'GET') return live
    if (method === 'PUT') throw Object.assign(new Error(), { status: 403 })
    assert.match(data.body, /Pass with one gap\n\n<details>.*## Checks\n\nMobile skipped.*<\/details>/s)
    return { ...data, html_url: 'comment' }
  })
})

test('changed range, unverifiable version and uncertain write need inspection', () => {
  for (const mutation of [{ base: { sha: 'new' } }, { head: { sha: 'new' } }, { state: 'closed' }]) {
    assert.throws(() => publish(input, method => {
      assert.equal(method, 'GET')
      return { ...live, ...mutation }
    }), /range changed/)
  }
  assert.throws(() => publish(input, (_, endpoint) => endpoint === path ? live :
    { number: 1, artifact: { ...input, number: 1, commit_oid: null } }), /verification failed/)
  assert.throws(() => publish(input, method => {
    if (method === 'GET') return live
    assert.equal(method, 'PUT')
    throw new Error('timeout')
  }), /timeout/)
})
