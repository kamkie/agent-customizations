import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {fileURLToPath} from 'node:url'
import test from 'node:test'
import {buildIndex, checkIndex, metadata, readCatalog, renderIndex} from '../scripts/external-references.mjs'

test('the offline command traces one HTTP fact to both B001 checks', () => {
  const script = fileURLToPath(new URL('../scripts/external-references.mjs', import.meta.url))
  const output = execFileSync(process.execPath, [script], {encoding: 'utf8'})
  assert.equal(output, renderIndex(readCatalog()))
  const unit = JSON.parse(output).units.find(unit => unit.id === 'HTTP-SEM-U1')
  assert.equal(unit.url, 'https://www.rfc-editor.org/rfc/rfc9110.html#section-15.4.5')
  const checks = unit.uses.filter(use => use.batch === 'B001').map(use => use.fixture)
  assert.ok(checks.includes('fixtures/browser-revalidation.md'))
  assert.ok(checks.includes('fixtures/provider-contract.md'))
})

// Mutation tests start from a known edition, reading state and set of consumers.
const provider = 'fixtures/provider.md'
const fact = (id, locator) => ({
  id, locator, fact: 'The example defines ' + locator, scope: 'v1', confidence: 'high',
  proposal: 'Check the response', caution: 'Other editions may differ',
})
const catalog = {
  register: [{id: 'DOC', publisher: 'Example', kind: 'standard', revision: 'v1', owner: 'HTTP', url: 'https://example.org/doc'}],
  digests: [{path: 'digests/doc.md', data: {
    source: 'DOC', revision: 'v1', state: 'extracted', checked: '2026-01-01', refreshOn: 'New edition',
    units: [fact('DOC-U1', 'status'), fact('DOC-U2', 'header')],
  }}],
  batches: [{
    id: 'B001', owner: 'HTTP', question: 'What gets returned?', checkpoint: 'extracted',
    sources: {DOC: 'v1'}, gaps: [], next: 'Compare traces',
    consumers: [
      {id: 'provider', adoption: 'proposed', units: ['DOC-U1', 'DOC-U2']},
      {id: 'browser', adoption: 'proposed', units: ['DOC-U1']},
    ],
  }],
  fixtures: new Map([
    [provider, '[DOC-U1](../digests/doc.md) [DOC-U2](../digests/doc.md)'],
    ['fixtures/browser.md', '[DOC-U1](../digests/doc.md)'],
  ]),
}
const batch = data => data.batches[0]
const reading = data => data.digests[0].data

test('a stale reading exposes affected consumers without changing adoption', () => {
  const copy = structuredClone(catalog)
  const saved = renderIndex(copy)
  checkIndex(saved, saved.replaceAll('\n', '\r\n'))
  reading(copy).state = 'stale'
  const changed = renderIndex(copy)
  assert.throws(() => checkIndex(changed, saved), /Stale reference index/)
  const unit = JSON.parse(changed).units[0]
  assert.equal(unit.state, 'stale')
  assert.deepEqual(unit.uses, JSON.parse(saved).units[0].uses)
})

test('a question can precede discovery of the first source', () => {
  const pending = {
    id: 'B001', owner: 'HTTP', question: 'Which status is returned?', checkpoint: 'in-progress',
    sources: {}, consumers: [], gaps: ['No primary source yet'], next: 'Identify the standard',
  }
  const data = {register: [], digests: [], fixtures: new Map(), batches: [pending]}
  assert.deepEqual(buildIndex(data).units, [])
  pending.gaps = []
  assert.throws(() => buildIndex(data), /expected consumers or an explicit gap/)
  pending.gaps = ['No primary source yet']
  pending.checkpoint = 'extracted'
  assert.throws(() => buildIndex(data), /missing source editions/)
  pending.checkpoint = 'in-progress'
  pending.sources = []
  assert.throws(() => buildIndex(data), /invalid sources map/)
})

test('an interrupted batch can identify a precise gap and later reuse a shared fact', () => {
  const copy = structuredClone(catalog)
  const pending = {
    id: 'B9001', question: 'Does a second provider return a body?', owner: 'HTTP',
    sources: {DOC: 'v1'}, checkpoint: 'in-progress', consumers: [],
    gaps: ['DOC: provider replay pending'], next: 'Inspect the trace',
  }
  copy.batches.push(pending)
  buildIndex(copy)
  pending.gaps = ['other: unrelated gap']
  assert.throws(() => buildIndex(copy), /B9001: no use or gap for DOC/)
  pending.gaps = []
  pending.checkpoint = 'extracted'
  pending.consumers.push({
    id: 'provider', units: ['DOC-U1'], adoption: 'adopted', revision: 'v1',
  })
  const index = buildIndex(copy)
  assert.equal(index.units[0].uses.at(-1).revision, 'v1')
  assert.equal(index.units.length, buildIndex(catalog).units.length)
})

test('a new reading can wait for its first consumer at a scoped gap', () => {
  const copy = structuredClone(catalog)
  copy.register.push({...copy.register[0], id: 'NEXT', revision: 'v2'})
  copy.digests.push({path: 'digests/next.md', data: {
    ...reading(copy), source: 'NEXT', revision: 'v2', units: [{...fact('NEXT-U1', 'status'), scope: 'v2'}],
  }})
  batch(copy).gaps.push('NEXT: outside this batch')
  assert.throws(() => buildIndex(copy), /No consumer or source gap for NEXT-U1/)
  const pending = {
    id: 'B002', owner: 'HTTP', question: 'Does v2 change the response?', checkpoint: 'in-progress',
    sources: {NEXT: 'v2'}, gaps: ['NEXT: awaiting trace'], consumers: [], next: 'Collect trace',
  }
  copy.batches.push(pending)
  assert.deepEqual(buildIndex(copy).units.at(-1).uses, [])
  pending.gaps = []
  pending.consumers.push({id: 'probe', units: ['NEXT-U1'], adoption: 'proposed'})
  copy.fixtures.set('fixtures/probe.md', '[NEXT-U1](../digests/next.md)')
  assert.equal(buildIndex(copy).units.at(-1).uses[0].consumer, 'probe')
})

test('an alias and canonical URL identify the same edition after a redirect', () => {
  const copy = structuredClone(catalog)
  const source = copy.register[0]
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
  ['duplicate ID', data => reading(data).units.push(reading(data).units[0]), /duplicate DOC-U1/],
  ['missing unit', data => batch(data).consumers[0].units.push('MISSING-U1'), /unknown unit MISSING-U1/],
  ['missing fixture', data => data.fixtures.delete(provider),
    /missing fixtures\/provider/],
  ['unowned fixture', data => data.fixtures.set('fixtures/unused.md', ''), /Orphan fixture/],
  ['removed citation', data => data.fixtures.set(provider, data.fixtures.get(provider).replace('[DOC-U1]', '[status]')),
    /missing citation DOC-U1/],
  ['misdirected citation', data => data.fixtures.set(provider, data.fixtures.get(provider).replace('doc.md', 'other.md')),
    /wrong digest for DOC-U1/],
  ['moved check', data => {
    const [from, to] = batch(data).consumers
    to.units.push(from.units.pop())
  }, /undeclared citation|missing citation/],
  ['wrong edition in batch', data => {batch(data).sources.DOC = 'v2'}, /edition mismatch for DOC/],
  ['wrong edition in digest', data => {reading(data).revision = 'old'}, /revision differs from register/],
  ['incomplete fact', data => {reading(data).units[0].caution = '  '}, /missing caution/],
  ['impossible date', data => {reading(data).checked = '2026-02-31'}, /invalid date/],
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
