import assert from 'node:assert/strict'
import {spawnSync} from 'node:child_process'
import {readFileSync} from 'node:fs'
import {posix} from 'node:path'
import test from 'node:test'
import {fileURLToPath} from 'node:url'
import {check} from '../check.mjs'

const root = new URL('../', import.meta.url)
const read = path => readFileSync(new URL(path, root), 'utf8')
const record = JSON.parse(read('example/record.json'))

test('review each stage with only the information available then', () => {
  const {outcome, ...delivery} = record
  const {evidence, delivery: build, ...design} = delivery
  assert.deepEqual(check(design, 'design'), [])
  assert.deepEqual(check(delivery, 'delivery'), [])
  assert.deepEqual(check(record), [])
  assert.match(check(design, 'delivery').join(), /record.evidence/)
  assert.match(check(delivery).join(), /record.outcome/)
})

const controls = [
  [/unknown goal/, r => { r.requirements[0].goal = 'G2' }],
  [/lacks a case/, r => { r.cases.pop() }],
  [/plan invalid or duplicate ID/, r => { r.plan.push(r.plan[0]) }],
  [/earlier step/, r => { r.plan[0].dependsOn.push('web') }],
  [/author as reader/, r => { r.challenge.reader = r.intake.author }],
  [/challenge needs a case/, r => { r.challenge.case = 'bad' }],
  [/unknown step/, r => { r.cases[0].step = 'design' }],
  [/needs a list/, r => { r.plan[0].dependsOn = null }],
  [/needs text/, r => { r.delivery.deviation = ' ' }],
  [/missing evidence/, r => { r.evidence.pop() }],
  [/evidence invalid or duplicate ID/, r => { r.evidence.push(r.evidence[0]) }],
  [/unknown evidence/, r => { r.evidence[0].case = 'other' }],
  [/stale revision/, r => { r.evidence[0].revision = 'bundle-1' }],
  [/tie expected/, r => { r.evidence[0].actual = '200 pl id 2' }],
  [/mismatched target/, r => { r.outcome.target = 'local' }],
  [/mismatched artifact/, r => { r.outcome.artifact = 'catalog-1.0' }],
  [/differs from release/, r => { r.outcome.actual = '2 of 100' }],
]
for (const [pattern, mutate] of controls) {
  test('detect ' + pattern.source, () => {
    const changed = structuredClone(record)
    mutate(changed)
    assert.match(check(changed).join('\n'), pattern)
  })
}

test('the CLI distinguishes complete, incomplete and unknown requests', () => {
  function run(...args) {
    return spawnSync(process.execPath, ['check.mjs', ...args],
      {cwd: fileURLToPath(root), encoding: 'utf8'})
  }
  const ok = run('example/record.json')
  assert.equal(ok.status, 0, ok.stderr)
  assert.match(ok.stdout, /outcome record consistent/)
  const blank = run('template.json', 'design')
  assert.equal(blank.status, 1)
  assert.match(blank.stderr, /record.intake.source/)
  assert.equal(run('example/record.json', 'unknown').status, 1)
})

test('the selection contains all linked documents and runnable examples', () => {
  const manifest = JSON.parse(read('workflow.json'))
  assert.equal(manifest.id, 'sdlc-full')
  assert.equal(manifest.schema, 1)
  const files = ['workflow.json', manifest.entry, ...manifest.requires,
    ...Object.values(manifest.examples).flatMap(({guide, test}) => [guide, test])]
  assert.equal(new Set(files).size, files.length)
  const linked = new Set()
  for (const file of files) {
    assert.match(file, /^(?:[a-z0-9-]+\/)*[A-Za-z0-9.-]+$/)
    const source = read(file)
    if (!file.endsWith('.md')) continue
    for (const [, href] of source.matchAll(/\]\(([^)]+)\)/g)) {
      const target = posix.join(posix.dirname(file), href)
      assert.ok(files.includes(target), file + ' links outside the selection to ' + href)
      if (file === manifest.entry) linked.add(target)
    }
  }
  for (const file of files.filter(path => path.endsWith('.md') && path !== manifest.entry)) {
    assert.ok(linked.has(file), 'Entry misses ' + file)
  }
})
