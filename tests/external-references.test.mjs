import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {fileURLToPath} from 'node:url'
import test from 'node:test'
import {buildIndex, checkIndex, metadata, readCatalog, renderIndex} from '../scripts/external-references.mjs'

const catalog = readCatalog()
const batch = data => data.batches.find(item => item.id === 'B001')
const semantics = data => data.digests.find(item => item.data.source === 'HTTP-SEM').data
const bodyless = index => index.units.find(unit => unit.id === 'HTTP-SEM-U1')
const provider = 'fixtures/provider-contract.md'

test('the offline command traces one HTTP fact to both B001 checks', () => {
  const script = fileURLToPath(new URL('../scripts/external-references.mjs', import.meta.url))
  const output = execFileSync(process.execPath, [script], {encoding: 'utf8'})
  assert.equal(output, renderIndex(catalog))
  const unit = bodyless(JSON.parse(output))
  assert.equal(unit.url, 'https://www.rfc-editor.org/rfc/rfc9110.html#section-15.4.5')
  assert.deepEqual(unit.uses.filter(use => use.batch === 'B001').map(use => use.fixture).sort(),
    ['fixtures/browser-revalidation.md', 'fixtures/provider-contract.md'])
})

test('a stale reading exposes affected consumers without changing adoption', () => {
  const copy = structuredClone(catalog)
  const saved = renderIndex(copy)
  checkIndex(saved, saved.replaceAll('\n', '\r\n'))
  semantics(copy).state = 'stale'
  const changed = renderIndex(copy)
  assert.throws(() => checkIndex(changed, saved), /Stale reference index/)
  const unit = bodyless(JSON.parse(changed))
  assert.equal(unit.state, 'stale')
  assert.deepEqual(unit.uses, bodyless(JSON.parse(saved)).uses)
})

test('an interrupted batch can identify a precise gap and later reuse a shared fact', () => {
  const copy = structuredClone(catalog)
  const pending = {
    id: 'B9001', question: 'Does a second provider return a body?', owner: 'HTTP',
    sources: {'HTTP-SEM': 'RFC 9110'}, checkpoint: 'in-progress', consumers: [],
    gaps: ['HTTP-SEM: provider replay pending'], next: 'Inspect the trace',
  }
  copy.batches.push(pending)
  buildIndex(copy)
  pending.gaps = ['other: unrelated gap']
  assert.throws(() => buildIndex(copy), /B9001: no use or gap for HTTP-SEM/)
  pending.gaps = []
  pending.checkpoint = 'extracted'
  pending.consumers.push({
    id: 'provider-contract', units: ['HTTP-SEM-U1'], adoption: 'adopted', revision: 'v1',
  })
  const index = buildIndex(copy)
  assert.equal(bodyless(index).uses.at(-1).revision, 'v1')
  assert.equal(index.units.length, buildIndex(catalog).units.length)
})

test('an alias and canonical URL identify the same edition after a redirect', () => {
  const copy = structuredClone(catalog)
  const source = copy.register.find(item => item.id === 'HTTP-SEM')
  const alias = 'https://example.org/old'
  source.aliases = [alias]
  copy.register.push({...source, aliases: [], id: 'REDIRECT', url: 'https://EXAMPLE.org:443/old'})
  assert.throws(() => buildIndex(copy), /REDIRECT: duplicate https:\/\/example.org\/old/)
  copy.register.at(-1).revision = 'another edition'
  buildIndex(copy)
})

test('metadata errors name the document', () => {
  const block = '```json\n{}\n```\n'
  assert.deepEqual(metadata(block.replaceAll('\n', '\r\n'), 'example.md'), {})
  for (const bad of ['', block + block, block.replace('{}', '{')]) {
    assert.throws(() => metadata(bad, 'example.md'), /example\.md:/)
  }
})

for (const [label, change, error] of [
  ['duplicate ID', data => semantics(data).units.push(semantics(data).units[0]), /duplicate HTTP-SEM-U1/],
  ['missing unit', data => batch(data).consumers[0].units.push('MISSING-U1'), /unknown unit MISSING-U1/],
  ['missing fixture', data => data.fixtures.delete(provider),
    /missing fixtures\/provider-contract/],
  ['unowned fixture', data => data.fixtures.set('fixtures/unused.md', ''), /Orphan fixture/],
  ['removed citation', data => data.fixtures.set(provider, data.fixtures.get(provider).replace('[HTTP-SEM-U1]', '[HTTP]')),
    /missing citation HTTP-SEM-U1/],
  ['misdirected citation', data => data.fixtures.set(provider, data.fixtures.get(provider).replace('openapi.md', 'http-caching.md')),
    /wrong digest for OAS301-U1/],
  ['moved check', data => {
    const [from, to] = batch(data).consumers
    to.units.push(from.units.pop())
  }, /undeclared citation|missing citation/],
  ['wrong edition in batch', data => {batch(data).sources.OAS301 = '3.1.1'}, /edition mismatch for OAS301/],
  ['wrong edition in digest', data => {semantics(data).revision = 'old'}, /revision differs from register/],
  ['incomplete fact', data => {semantics(data).units[0].caution = '  '}, /missing caution/],
  ['impossible date', data => {semantics(data).checked = '2026-02-31'}, /invalid date/],
  ['missing adoption revision', data => {
    const consumer = batch(data).consumers[0]
    consumer.adoption = 'adopted'
    delete consumer.revision
  }, /missing revision/],
]) {
  test('rejects ' + label, () => {
    const copy = structuredClone(catalog)
    change(copy)
    assert.throws(() => buildIndex(copy), error)
  })
}
