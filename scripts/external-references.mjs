// Offline index of the repository's public research notes. No agent home is read.
import {readFileSync, readdirSync} from 'node:fs'
import {join, resolve} from 'node:path'
import {fileURLToPath} from 'node:url'

const root = fileURLToPath(new URL('../external-references/', import.meta.url))

function check(ok, message) {
  if (!ok) throw new Error(message)
}

function fields(record, keys, label) {
  for (const key of keys) {
    check(typeof record?.[key] === 'string' && record[key].trim(), `${label}: missing ${key}`)
  }
}

function add(map, key, value, label) {
  check(!map.has(key), `${label}: duplicate ${key}`)
  map.set(key, value)
}

export function metadata(markdown, file) {
  const blocks = [...markdown.matchAll(/^```json\r?\n([\s\S]*?)^```\s*$/gm)]
  check(blocks.length === 1, `${file}: expected one JSON block`)
  try {
    return JSON.parse(blocks[0][1])
  } catch (error) {
    throw new Error(`${file}: ${error.message}`)
  }
}

function documents(dir) {
  return readdirSync(join(root, dir), {recursive: true})
    .filter(path => path.endsWith('.md'))
    .map(path => dir + '/' + path.replaceAll('\\', '/')).sort()
}

export function readCatalog() {
  const read = path => metadata(readFileSync(join(root, path), 'utf8'), path)
  return {
    register: read('register.md'),
    batches: read('batches.md'),
    digests: documents('digests').map(path => ({path, data: read(path)})),
    fixtures: new Map(documents('fixtures').map(path => [path, readFileSync(join(root, path), 'utf8')])),
  }
}

export function buildIndex({register, batches, digests, fixtures}) {
  check(Array.isArray(register), 'Invalid source register')
  check(Array.isArray(batches) && batches.length, 'Empty batch tracker')
  const sources = new Map()
  const urls = new Map()
  for (const source of register) {
    fields(source, ['id', 'publisher', 'kind', 'revision', 'owner', 'url'], 'register')
    check(/^[A-Z][A-Z0-9-]*$/.test(source.id), 'Invalid source ID: ' + source.id)
    add(sources, source.id, source, 'register')
    // Redirects are resolved during gathering. Aliases prevent accidental re-registration.
    check(source.aliases === undefined || Array.isArray(source.aliases), source.id + ': invalid aliases')
    for (const address of [source.url, ...(source.aliases ?? [])]) {
      check(typeof address === 'string' && URL.canParse(address), source.id + ': invalid URL')
      const url = new URL(address)
      check(url.protocol === 'https:' && !url.username && !url.password && !url.hash,
        source.id + ': expected a public HTTPS document URL')
      add(urls, url.href + ' @ ' + source.revision, source.id, source.id)
    }
  }

  const readings = new Map()
  const units = new Map()
  for (const {path, data} of digests) {
    fields(data, ['source', 'revision', 'checked', 'state', 'refreshOn'], path)
    const source = sources.get(data.source)
    check(source, path + ': unknown source ' + data.source)
    check(data.revision === source.revision, path + ': revision differs from register')
    add(readings, source.id, path, path)
    const date = new Date(data.checked)
    check(!isNaN(date) && date.toISOString().slice(0, 10) === data.checked, path + ': invalid date')
    check(['extracted', 'reviewed', 'stale'].includes(data.state), path + ': invalid state')
    check(Array.isArray(data.units) && data.units.length, path + ': missing evidence units')
    for (const unit of data.units) {
      fields(unit, ['id', 'locator', 'fact', 'scope', 'proposal', 'caution', 'confidence'], path)
      check(new RegExp('^' + source.id + '-U[1-9][0-9]*$').test(unit.id), path + ': invalid unit ' + unit.id)
      check(['high', 'medium', 'low'].includes(unit.confidence), unit.id + ': invalid confidence')
      add(units, unit.id, {
        ...unit, digest: path, source: source.id, revision: source.revision,
        url: source.url + '#' + unit.locator, checked: data.checked, state: data.state,
        refreshOn: data.refreshOn, uses: [],
      }, path)
    }
  }

  const questions = new Map()
  const expectedCitations = new Map()
  const sourcesWithGaps = new Set()
  for (const batch of batches) {
    fields(batch, ['id', 'owner', 'question', 'checkpoint', 'next'], 'tracker')
    const {id, sources: scope, consumers, gaps} = batch
    check(/^B[0-9]{3,}$/.test(id), 'Invalid batch ID: ' + id)
    add(questions, id, batch, 'tracker')
    check(['in-progress', 'extracted'].includes(batch.checkpoint), id + ': invalid checkpoint')
    check(Array.isArray(gaps) && gaps.every(gap => typeof gap === 'string' && gap.trim()), id + ': invalid gaps')
    check(Array.isArray(consumers) && (consumers.length || gaps.length), id + ': expected consumers or an explicit gap')
    check(scope && typeof scope === 'object' && !Array.isArray(scope), id + ': invalid sources map')
    const discovering = batch.checkpoint === 'in-progress' && !consumers.length && gaps.length
    check(Object.keys(scope).length || discovering, id + ': missing source editions')
    const seen = new Set()
    const covered = new Set()
    for (const consumer of consumers) {
      fields(consumer, ['id', 'adoption'], id)
      const label = id + '/' + consumer.id
      check(!seen.has(consumer.id), label + ': duplicate consumer')
      seen.add(consumer.id)
      const fixture = 'fixtures/' + consumer.id + '.md'
      check(fixtures.has(fixture), label + ': missing ' + fixture)
      if (!expectedCitations.has(fixture)) expectedCitations.set(fixture, new Set())
      check(['proposed', 'adopted', 'declined'].includes(consumer.adoption), label + ': invalid adoption')
      if (consumer.adoption === 'adopted') fields(consumer, ['revision'], label)
      check(Array.isArray(consumer.units) && consumer.units.length, label + ': missing unit IDs')
      check(new Set(consumer.units).size === consumer.units.length, label + ': duplicate unit reference')
      for (const key of consumer.units) {
        const unit = units.get(key)
        check(unit, label + ': unknown unit ' + key)
        check(scope[unit.source] === unit.revision, label + ': source edition mismatch for ' + key)
        covered.add(unit.source)
        expectedCitations.get(fixture).add(key)
        unit.uses.push({batch: id, consumer: consumer.id, fixture, adoption: consumer.adoption, revision: consumer.revision})
      }
    }
    for (const [source, edition] of Object.entries(scope)) {
      check(sources.has(source) && sources.get(source).revision === edition, id + ': unknown source edition ' + source)
      const gap = gaps.some(text => text.startsWith(source + ': ') && text.slice(source.length + 2).trim())
      check(covered.has(source) || gap, id + ': no use or gap for ' + source)
      if (gap) sourcesWithGaps.add(source)
    }
  }
  // A check reused by several batches cites the union of their declared units.
  for (const [fixture, text] of fixtures) {
    const expected = expectedCitations.get(fixture)
    check(expected, 'Orphan fixture: ' + fixture)
    const cited = new Set()
    for (const [, key, target] of text.matchAll(/\[([A-Z][A-Z0-9-]*-U\d+)\]\(([^)]+)\)/g)) {
      check(expected.has(key), fixture + ': undeclared citation ' + key)
      check(target === '../' + units.get(key).digest, fixture + ': wrong digest for ' + key)
      cited.add(key)
    }
    for (const key of expected) check(cited.has(key), fixture + ': missing citation ' + key)
  }
  for (const unit of units.values()) {
    check(unit.uses.length || sourcesWithGaps.has(unit.source), 'No consumer or source gap for ' + unit.id)
  }
  return {register, batches, units: [...units.values()]}
}

export function renderIndex(catalog) {
  return JSON.stringify(buildIndex(catalog), null, 2) + '\n'
}

export function checkIndex(index, saved) {
  check(saved.replaceAll('\r\n', '\n') === index, 'Stale reference index')
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const index = renderIndex(readCatalog())
  const args = process.argv.slice(2)
  if (args.length === 0) process.stdout.write(index)
  else if (args.length === 2 && args[0] === '--check-index') {
    checkIndex(index, readFileSync(args[1], 'utf8'))
  } else throw new Error('Usage: node scripts/external-references.mjs [--check-index <file>]')
}
