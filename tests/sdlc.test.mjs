import assert from 'node:assert/strict'
import {spawnSync} from 'node:child_process'
import {copyFileSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {dirname, join, relative} from 'node:path'
import {fileURLToPath} from 'node:url'
import test from 'node:test'

const root = new URL('../packages/sdlc/', import.meta.url)
const workflow = JSON.parse(readFileSync(new URL('workflow.json', root)))
const cases = Object.values(workflow.examples)
const files = [
  'workflow.json', workflow.entry, ...workflow.requires,
  ...cases.flatMap(example => [example.guide, example.test]),
]

// The package should be usable from these files alone. Catch missing and
// unlisted support files before a selection leaves the authoring checkout.
const inventory = readdirSync(root, {recursive: true, withFileTypes: true})
  .filter(entry => !entry.isDirectory())
  .map(entry => {
    assert.ok(entry.isFile(), entry.name)
    const folder = entry.parentPath ?? entry.path
    return relative(fileURLToPath(root), join(folder, entry.name)).replaceAll('\\', '/')
  })
assert.deepEqual(files.sort(), inventory.sort())

test('the guide routes to each portable example and the handoff', () => {
  assert.equal(workflow.schema, 1)
  assert.equal(workflow.id, 'sdlc')
  const guide = readFileSync(new URL(workflow.entry, root), 'utf8')
  for (const path of [...workflow.requires, ...cases.map(example => example.guide)]) {
    assert.ok(guide.includes('](' + path + ')'), 'Guide misses ' + path)
  }
})

test('all examples work in the detached selection', t => {
  const cwd = mkdtempSync(join(tmpdir(), 'sdlc copy '))
  t.after(() => rmSync(cwd, {recursive: true, maxRetries: 3}))
  copyFileSync(new URL('../../LICENSE', root), join(cwd, 'LICENSE'))
  for (const file of files) {
    const destination = join(cwd, file)
    mkdirSync(dirname(destination), {recursive: true})
    copyFileSync(new URL(file, root), destination)
  }
  const env = {...process.env}
  delete env.NODE_TEST_CONTEXT
  const run = spawnSync(process.execPath, ['--test', ...cases.map(item => item.test)],
    {cwd, env, encoding: 'utf8'})
  assert.ifError(run.error)
  assert.equal(run.status, 0, run.stdout + run.stderr)
})
