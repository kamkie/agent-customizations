import assert from 'node:assert/strict'
import {spawnSync} from 'node:child_process'
import {copyFileSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {dirname, join, relative, resolve} from 'node:path'
import {fileURLToPath} from 'node:url'
import test from 'node:test'
import {buildIndex, readCatalog} from '../scripts/external-references.mjs'

for (const [id, consumer] of [['technologies', 'technology-discovery'], ['ops', 'ops-outcome']]) {
  test('source impact covers every ' + id + ' guide citation', () => {
    const {units} = buildIndex(readCatalog())
    const ids = units.filter(unit => unit.uses.some(use => use.consumer === consumer))
      .map(unit => unit.id)
    const source = fileURLToPath(new URL('../packages/' + id + '/', import.meta.url))
    const cited = new Set()
    for (const path of readdirSync(source, {recursive: true}).filter(path => path.endsWith('.md'))) {
      const body = readFileSync(join(source, path), 'utf8')
      for (const [key] of body.matchAll(/\b[A-Z][A-Z0-9-]*-U\d+\b/g)) cited.add(key)
    }
    assert.ok(cited.size)
    assert.deepEqual([...cited].sort(), ids.sort())
  })
}

for (const id of ['technologies', 'ops']) {
  test(id + ' examples work from the declared portable files', t => {
    const source = fileURLToPath(new URL('../packages/' + id + '/', import.meta.url))
    const read = path => readFileSync(join(source, path), 'utf8')
    const manifest = JSON.parse(read('workflow.json'))
    assert.equal(manifest.schema, 1)
    assert.equal(manifest.id, id)
    const cases = Object.values(manifest.examples)
    assert.ok(cases.length)
    const files = ['workflow.json', manifest.entry, ...manifest.requires,
      ...cases.flatMap(example => [example.guide, example.test])]
    const actual = readdirSync(source, {recursive: true, withFileTypes: true})
      .filter(entry => !entry.isDirectory())
      .map(entry => {
        assert.ok(entry.isFile(), entry.name)
        return relative(source, join(entry.parentPath ?? entry.path, entry.name)).replaceAll('\\', '/')
      })
    assert.deepEqual(files.sort(), actual.sort())

    const cwd = mkdtempSync(join(tmpdir(), 'portable ' + id + ' '))
    t.after(() => rmSync(cwd, {recursive: true, maxRetries: 3}))
    assert.match(read(manifest.entry), /\bLICENSE\b/)
    copyFileSync(new URL('../LICENSE', import.meta.url), join(cwd, 'LICENSE'))
    for (const file of files) {
      if (file.endsWith('.md')) {
        for (const [, target] of read(file).matchAll(/\]\(([^)#\s]+)(?:#[^)]*)?\)/g)) {
          if (/^https?:/.test(target)) continue
          const path = resolve(source, dirname(file), target)
          assert.ok(files.includes(relative(source, path).replaceAll('\\', '/')), file + ' -> ' + target)
        }
      }
      const path = join(cwd, file)
      mkdirSync(dirname(path), {recursive: true})
      copyFileSync(join(source, file), path)
    }

    const env = {...process.env}
    delete env.NODE_TEST_CONTEXT
    const run = spawnSync(process.execPath, ['--test', ...cases.map(item => item.test)],
      {cwd, env, encoding: 'utf8'})
    assert.ifError(run.error)
    assert.equal(run.status, 0, run.stdout + run.stderr)
  })
}
