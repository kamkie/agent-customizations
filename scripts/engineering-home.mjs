// Read the committed workflow from Git. The exported directory has no runtime
// dependency on this tool, the authoring checkout or a personal agent profile.
import {spawnSync} from 'node:child_process'
import {createHash} from 'node:crypto'
import {isDeepStrictEqual, parseArgs} from 'node:util'
import {mkdirSync, mkdtempSync, lstatSync, readFileSync, renameSync, rmSync, writeFileSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {dirname, join, resolve} from 'node:path'

const packages = new Set(['sdlc', 'sdlc-full', 'technologies', 'ops'])
const prefixFor = id => 'packages/' + id + '/'
function packageId(id) {
  requireValue(packages.has(id), 'Unknown workflow package: ' + id)
  return id
}
const receipt = 'UPSTREAM.json'
const text = bytes => new TextDecoder('utf-8', {fatal: true, ignoreBOM: true}).decode(bytes)
const lf = content => content.replaceAll('\r\n', '\n')
const hash = content => createHash('sha256').update(lf(content)).digest('hex')

function requireValue(value, message) {
  if (!value) throw new Error(message)
  return value
}

function git(cwd, args, {input, allowed = [0]} = {}) {
  // GIT_DIFF_OPTS overrides even an explicit --unified on the command line.
  const env = {...process.env, GIT_DIFF_OPTS: undefined}
  const result = spawnSync('git', args, {cwd, input, env, maxBuffer: 16 * 1024 * 1024})
  if (result.error) throw result.error
  if (!allowed.includes(result.status)) {
    throw new Error(text(result.stderr).trim() || 'git ' + args[0] + ' failed')
  }
  return text(result.stdout)
}

function portable(path) {
  // Names are relative to the selected directory on both Windows and POSIX.
  requireValue(typeof path === 'string' && path.split('/').every(part =>
    /^[a-z0-9][a-z0-9._-]*$/i.test(part) && !part.endsWith('.') &&
    !/^(con|prn|aux|nul|com\d|lpt\d)(\.|$)/i.test(part)), 'Invalid workflow path: ' + path)
  return path
}

function select(workflow, id) {
  requireValue(workflow.schema === 1 && workflow.id === id &&
    Array.isArray(workflow.requires) && workflow.examples && !Array.isArray(workflow.examples) &&
    typeof workflow.examples === 'object' && Object.keys(workflow.examples).length, 'Invalid workflow package: ' + id)
  const files = ['workflow.json', workflow.entry, ...workflow.requires]
  for (const {guide, test} of Object.values(workflow.examples)) files.push(guide, test)
  const names = new Set([receipt.toLowerCase(), 'license'])
  for (const file of files) {
    const key = portable(file).toLowerCase()
    requireValue(!names.has(key), 'Duplicate or reserved path: ' + file)
    names.add(key)
  }
  return files.sort()
}

function release(repo, rev, id = 'sdlc') {
  const prefix = prefixFor(packageId(id))
  const revision = git(repo, ['rev-parse', '--verify', '--end-of-options', rev + '^{commit}']).trim()
  const records = git(repo, ['ls-tree', '-rz', revision, '--', 'LICENSE', prefix]).split('\0')
  const tree = new Map()
  for (const record of records.filter(Boolean)) {
    const [mode, type, oid] = record.slice(0, record.indexOf('\t')).split(' ')
    const path = record.slice(record.indexOf('\t') + 1)
    if (type === 'blob' && mode === '100644') tree.set(path, oid)
  }
  const blob = path => git(repo, ['cat-file', 'blob', requireValue(tree.get(path), 'Missing regular file: ' + path)])
  const manifest = blob(prefix + 'workflow.json')
  const workflow = JSON.parse(manifest)
  const files = new Map([['LICENSE', blob('LICENSE')]])
  for (const path of select(workflow, id)) {
    files.set(path, path === 'workflow.json' ? manifest : blob(prefix + path))
  }
  const metadata = {
    schema: 1, revision, source: prefix, runtime: 'Node.js 20+ for examples',
    files: Object.fromEntries([...files].map(([path, value]) => [path, hash(value)])),
  }
  files.set(receipt, JSON.stringify(metadata, null, 2) + '\n')
  return {files, metadata, entry: workflow.entry}
}

function local(root, path) {
  let file = root
  for (const part of portable(path).split('/')) {
    file = join(file, part)
    const stat = lstatSync(file, {throwIfNoEntry: false})
    if (!stat) return undefined
    requireValue(!stat.isSymbolicLink(), 'Unexpected link: ' + file)
  }
  requireValue(lstatSync(file).isFile(), 'Expected a file: ' + file)
  return text(readFileSync(file))
}

function write(root, path, value) {
  const file = join(root, portable(path))
  mkdirSync(dirname(file), {recursive: true})
  writeFileSync(file, value, {flag: 'wx'})
}

function snapshot({repo, rev, out, home, package: selected = ['sdlc']}) {
  const selections = selected.map(value => {
    const [id, pin, ...rest] = value.split('@')
    requireValue(!rest.length && (pin === undefined || /^(?:[a-f0-9]{40}|[a-f0-9]{64})$/.test(pin)), 'Expected a full Git object ID: ' + value)
    packageId(id)
    return {id, pin}
  })
  requireValue(selections.length > 0 && new Set(selections.map(item => item.id)).size === selections.length, 'Duplicate workflow package')
  requireValue(home || selections.length === 1, 'Multiple packages require --home')
  const revision = git(repo, ['rev-parse', '--verify', '--end-of-options', rev + '^{commit}']).trim()
  const releases = selections.map(({id, pin}) => {
    try {
      const pack = release(repo, pin || revision, id)
      requireValue(!pin || pack.metadata.revision === pin, 'Package pin must identify a commit: ' + pin)
      return {id, ...pack}
    } catch (error) {
      throw new Error(id + '@' + (pin || revision) + ': ' + error.message, {cause: error})
    }
  })
  const {id, files, metadata, entry} = releases[0]
  // Build next to the destination and publish the complete directory in one rename.
  const stage = mkdtempSync(join(dirname(out), '.engineering-'))
  try {
    const output = join(stage, 'output')
    mkdirSync(output)
    for (const pack of releases) {
      const target = home ? join(output, pack.id) : output
      for (const [path, value] of pack.files) write(target, path, value)
    }
    if (home) {
      // The database container reads the checkout directly, before any text normalization.
      if (releases.some(pack => pack.id === 'ops' && pack.files.has('migration/restore.sh'))) {
        writeFileSync(join(output, '.gitattributes'), 'ops/migration/restore.sh text eol=lf\n', {flag: 'wx'})
      }
      for (const name of ['README.md', 'AGENTS.md', 'CLAUDE.md']) {
        let page = readFileSync(new URL('./engineering-home/' + name + '.in', import.meta.url), 'utf8')
          .replaceAll('sdlc/', id + '/')
          .replaceAll('`sdlc`', '`' + id + '`')
          .replaceAll('{{entry}}', entry)
          .replaceAll('{{handoff}}', files.has('handoff.md') ? '[handoff](' + id + '/handoff.md)' : 'handoff')
        for (const [, path] of page.matchAll(new RegExp('\\]\\(' + id + '/([^)]+)\\)', 'g'))) {
          requireValue(files.has(path), 'Missing starter link target: ' + path)
        }
        if (name === 'AGENTS.md' && releases.length > 1) {
          page += '\nSee the [home page](README.md#other-selected-workflows) to choose among the other selected workflows.\n'
        }
        if (id !== 'sdlc' && name === 'README.md') {
          page = page.replace('This exercises the supplied examples, including local HTTP.',
            'This exercises the supplied examples.')
        }
        if (name === 'README.md' && releases.length > 1) {
          page += '\n## Other selected workflows\n\n' + releases.slice(1).map(pack =>
            '- [' + pack.id + '](' + pack.id + '/' + pack.entry + ')').join('\n') + '\n'
        }
        write(output, name, page)
      }
    }
    requireValue(!lstatSync(out, {throwIfNoEntry: false}), 'Destination already exists: ' + out)
    renameSync(output, out)
    if (releases.length === 1) {
      return {revision: metadata.revision, directory: home ? join(out, id) : out, count: files.size}
    }
    return {packages: releases.map(pack => ({
      id: pack.id, revision: pack.metadata.revision, directory: join(out, pack.id), count: pack.files.size,
    }))}
  } finally {
    rmSync(stage, {recursive: true})
  }
}

function inspect(from, repo) {
  const metadata = JSON.parse(requireValue(local(from, receipt), 'Missing ' + receipt))
  const match = /^packages\/(sdlc|sdlc-full|technologies|ops)\/$/.exec(metadata.source)
  requireValue(match, 'Invalid ' + receipt)
  const id = match[1]
  requireValue(metadata.schema === 1 && /^(?:[a-f0-9]{40}|[a-f0-9]{64})$/.test(metadata.revision) &&
    metadata.source === prefixFor(id) && metadata.files?.['workflow.json'] && metadata.files.LICENSE, 'Invalid ' + receipt)
  const base = repo && release(repo, metadata.revision, id)
  if (base) requireValue(isDeepStrictEqual(metadata, base.metadata), 'Import metadata differs from the pinned source')
  const changes = []
  for (const [path, digest] of Object.entries(metadata.files)) {
    const content = local(from, path)
    if (content === undefined || hash(content) !== digest) changes.push(path)
  }
  return {base, id, revision: metadata.revision, changes}
}

function reconcile(dir, path, previous, current, next) {
  const same = (a, b) => a === b || (a !== undefined && b !== undefined && lf(a) === lf(b))
  if (same(previous, next) || same(current, next)) return current
  if (same(previous, current)) return next
  const conflict = 'Resolve local and incoming changes to ' + path
  requireValue([previous, current, next].every(value => value !== undefined), conflict)
  const inputs = [current, previous, next]
  inputs.forEach((value, i) => writeFileSync(join(dir, String(i)), lf(value)))
  const result = spawnSync('git', ['merge-file', '-p', '0', '1', '2'], {cwd: dir})
  if (result.error) throw result.error
  requireValue(result.status === 0, conflict)
  return text(result.stdout)
}

function update({repo, rev, from, preview, resolved = []}) {
  const {base, id, changes} = inspect(from, repo)
  const next = release(repo, rev, id)
  const paths = new Set([...base.files.keys(), ...next.files.keys()])
  for (const path of resolved) {
    requireValue(paths.has(path) && path !== receipt && base.files.get(path) !== next.files.get(path),
      'Expected a changed workflow file for --resolved: ' + path)
  }
  const names = new Map()
  for (const path of paths) {
    const key = path.toLowerCase()
    requireValue(!names.has(key), 'Case-only rename: ' + names.get(key) + ' to ' + path)
    names.set(key, path)
  }
  // A later revert can restore only changes that preceded the import commit.
  const pending = git(from, ['--literal-pathspecs', 'status', '--porcelain=v1',
    '--untracked-files=all', '--ignored', '--', ...paths])
  requireValue(!pending, 'Uncommitted selection paths. Save local work separately before import:\n' + pending)
  const dir = mkdtempSync(join(tmpdir(), 'sdlc-update-'))
  try {
    const before = join(dir, 'before')
    const after = join(dir, 'after')
    mkdirSync(before)
    mkdirSync(after)
    const changed = []
    for (const path of paths) {
      const current = local(from, path)
      if (resolved.includes(path)) continue
      const result = reconcile(dir, path, base.files.get(path), current, next.files.get(path))
      if (current === result) continue
      changed.push(path)
      if (current !== undefined) write(before, path, current)
      if (result !== undefined) write(after, path, result)
    }
    // Let Git check the complete patch before writing. Files outside the
    // selection stay out of the patch. The consumer controls staging.
    if (changed.length) {
      const input = git(dir, ['diff', '--no-index', '--binary', '--no-renames',
        '--no-ext-diff', '--no-textconv', '--no-color', '--unified=3',
        '--src-prefix=a/', '--dst-prefix=b/', '--', 'before', 'after'], {allowed: [1]})
      const top = git(from, ['rev-parse', '--show-toplevel']).trim()
      const folder = git(from, ['rev-parse', '--show-prefix']).trim()
      const apply = ['apply', '-p2', '--whitespace=nowarn']
      if (folder) apply.push('--directory=' + folder)
      git(top, [...apply, '--check', '-'], {input})
      if (!preview) git(top, [...apply, '-'], {input})
    }
    return {revision: next.metadata.revision, localChanges: changes, resolved, changed, preview: Boolean(preview)}
  } finally {
    rmSync(dir, {recursive: true})
  }
}

function main() {
  const {positionals, values} = parseArgs({
    allowPositionals: true,
    options: {
      repo: {type: 'string'}, rev: {type: 'string'}, from: {type: 'string'},
      out: {type: 'string'}, home: {type: 'boolean'}, preview: {type: 'boolean'},
      resolved: {type: 'string', multiple: true}, package: {type: 'string', multiple: true},
    },
  })
  const commands = {
    export: {required: ['repo', 'rev', 'out'], optional: ['home', 'package'], run: snapshot},
    status: {required: ['from'], optional: ['repo'], run: ({from, repo}) => {
      const {revision, changes} = inspect(from, repo)
      return {revision, changes}
    }},
    update: {required: ['repo', 'rev', 'from'], optional: ['preview', 'resolved'], run: update},
  }
  const [name] = positionals
  requireValue(positionals.length === 1 && Object.hasOwn(commands, name),
    'Use export, status or update. See docs/engineering-home.md.')
  const {required, optional, run} = commands[name]
  for (const key of required) requireValue(values[key], 'Missing --' + key)
  for (const key of Object.keys(values)) {
    requireValue(required.includes(key) || optional.includes(key), 'Unexpected --' + key)
    if (['from', 'repo', 'out'].includes(key)) values[key] = resolve(values[key])
  }
  return run(values)
}

try {
  console.log(JSON.stringify(main(), null, 2))
} catch (error) {
  console.error(error.message)
  process.exitCode = 1
}
