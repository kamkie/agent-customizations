import assert from 'node:assert/strict'
import {execFileSync, spawnSync} from 'node:child_process'
import {mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {dirname, join} from 'node:path'
import test from 'node:test'
import {fileURLToPath} from 'node:url'

const tool = fileURLToPath(new URL('../scripts/engineering-home.mjs', import.meta.url))
const read = file => readFileSync(file, 'utf8')
function put(file, content) {
  mkdirSync(dirname(file), {recursive: true})
  writeFileSync(file, content)
}

function lab(t) {
  const root = mkdtempSync(join(tmpdir(), 'engineering home '))
  t.after(() => rmSync(root, {recursive: true, force: true, maxRetries: 3}))
  const home = join(root, 'empty settings')
  mkdirSync(home)
  const env = {
    ...process.env, HOME: home, USERPROFILE: home, CODEX_HOME: home,
    COPILOT_HOME: home, CLAUDE_CONFIG_DIR: home, ANTIGRAVITY_CONFIG_DIR: home,
    GIT_CONFIG_NOSYSTEM: '1', GIT_CONFIG_GLOBAL: join(root, 'empty.gitconfig'),
    GIT_AUTHOR_NAME: 'Example', GIT_AUTHOR_EMAIL: 'owner@example.test',
    GIT_COMMITTER_NAME: 'Example', GIT_COMMITTER_EMAIL: 'owner@example.test',
  }
  delete env.NODE_TEST_CONTEXT
  const run = (cwd, command, args) => execFileSync(command, args, {cwd, env, encoding: 'utf8', stdio: 'pipe'})
  const git = (cwd, ...args) => run(cwd, 'git', args).trim()
  const commit = (cwd, name) => {
    git(cwd, 'add', '.')
    git(cwd, 'commit', '-qm', name)
    return git(cwd, 'rev-parse', 'HEAD')
  }
  function cli(...args) {
    const result = spawnSync(process.execPath, [tool, ...args], {cwd: root, env, encoding: 'utf8'})
    if (result.error) throw result.error
    if (result.status !== 0) throw new Error(result.stderr.trim() || 'CLI failed')
    return JSON.parse(result.stdout)
  }

  const source = join(root, 'toolkit')
  const folder = join(source, 'packages', 'sdlc')
  const manifest = {
    schema: 1, id: 'sdlc', entry: 'README.md', requires: ['guide.md'],
    examples: {fix: {guide: 'fix/README.md', test: 'fix/example.test.mjs'}},
  }
  const save = () => put(join(folder, 'workflow.json'), JSON.stringify(manifest))
  git(root, 'init', '-q', '--initial-branch=main', source)
  save()
  put(join(source, 'AGENTS.md'), 'Author preferences')
  put(join(source, 'LICENSE'), 'Example license')
  put(join(source, 'hooks', 'settings.json'), '{}')
  put(join(folder, 'unlisted.md'), 'An unrelated file')
  put(join(folder, 'README.md'), 'First\nA\nB\nC\nD\nLast\n')
  put(join(folder, 'guide.md'), 'Read locally\n')
  put(join(folder, 'fix/README.md'), 'Example\n')
  put(join(folder, 'fix/example.test.mjs'),
    "import assert from 'node:assert/strict'\nimport {readFileSync} from 'node:fs'\n" +
    "assert.match(readFileSync(new URL('../guide.md', import.meta.url), 'utf8'), /locally/)\n")
  const first = commit(source, 'first selection')
  const exportTo = (out, ...more) => cli('export', '--repo', source, '--rev', first, '--out', out, ...more)
  return {root, source, folder, home, env, git, commit, run, cli, manifest, save, first, exportTo}
}

test('standalone home comes from committed files and runs disconnected', t => {
  const {root, source, folder, home, run, cli, first, exportTo} = lab(t)
  const out = join(root, 'project portfolio')
  put(join(folder, 'README.md'), 'Uncommitted working notes')
  const pack = exportTo(out, '--home').directory
  if (process.platform !== 'win32') {
    assert.equal(statSync(out).mode & 0o777, statSync(home).mode & 0o777)
  }
  assert.deepEqual(readdirSync(out).sort(), ['AGENTS.md', 'CLAUDE.md', 'README.md', 'sdlc'])
  assert.match(read(join(out, 'AGENTS.md')), /sdlc\/README.md/)
  assert.doesNotMatch(read(join(out, 'AGENTS.md')), /handoff\.md/)
  assert.equal(read(join(out, 'CLAUDE.md')).trim(), '@AGENTS.md')
  assert.deepEqual(readdirSync(pack).sort(), ['LICENSE', 'README.md', 'UPSTREAM.json', 'fix', 'guide.md', 'workflow.json'])
  assert.equal(read(join(pack, 'LICENSE')), 'Example license')
  assert.match(read(join(pack, 'README.md')), /^First/)
  assert.throws(() => exportTo(out), /Destination already exists/)
  assert.deepEqual(cli('status', '--from', pack, '--repo', source), {revision: first, changes: []})
  rmSync(source, {recursive: true})
  run(pack, process.execPath, ['--test'])
  assert.deepEqual(cli('status', '--from', pack), {revision: first, changes: []})
  assert.deepEqual(readdirSync(home), [])
})

test('starter links follow a nested entry and selected handoff', t => {
  const {root, source, folder, cli, commit, save, manifest} = lab(t)
  const out = join(root, 'new home')
  manifest.entry = 'guides/start.md'
  manifest.requires.push('handoff.md')
  put(join(folder, manifest.entry), 'Start here')
  put(join(folder, 'handoff.md'), 'Handoff')
  save()
  commit(source, 'move entry')
  cli('export', '--repo', source, '--rev', 'HEAD', '--out', out, '--home')
  for (const name of ['AGENTS.md', 'README.md']) {
    const page = read(join(out, name))
    assert.ok(page.includes('](sdlc/guides/start.md)'))
    assert.ok(page.includes('](sdlc/handoff.md)'))
    for (const [, path] of page.matchAll(/\]\(([^)]+)\)/g)) assert.ok(read(join(out, path)))
  }
})

test('ordinary pulls keep a local contribution through update, conflict and rollback', t => {
  const {root, git, commit, cli, source, folder, first, exportTo, run} = lab(t)
  const team = join(root, 'team')
  const desk = join(root, 'teammate')
  const sub = 'tools/engineering change'
  const pack = join(team, sub)
  git(root, 'init', '-q', '--initial-branch=main', team)
  mkdirSync(dirname(pack))
  exportTo(pack)
  put(join(team, 'README.md'), 'Team entry\n')
  put(join(pack, 'local.md'), 'Team-owned notes\n')
  commit(team, 'adopt')
  git(root, 'clone', '-q', '--no-local', team, desk)
  const clone = join(desk, sub)
  const file = join(clone, 'README.md')
  run(clone, process.execPath, ['--test'])

  git(desk, 'switch', '-qc', 'local-edit')
  put(file, read(file).replace('First', 'Team'))
  commit(desk, 'colleague contribution')
  git(desk, 'push', '-q', 'origin', 'local-edit')
  git(team, 'merge', '--ff-only', 'local-edit')
  git(desk, 'switch', '-q', 'main')
  git(desk, 'pull', '--ff-only')
  const local = read(file)
  assert.deepEqual(cli('status', '--from', clone).changes, ['README.md'])

  const update = (...args) => cli('update', '--repo', source, '--rev', 'HEAD', '--from', pack, ...args)
  put(join(folder, 'README.md'), 'First\nA\nB\nC\nD\nNew\n')
  const second = commit(source, 'compatible change')
  const candidate = update('--preview')
  assert.deepEqual(candidate.changed, ['README.md', 'UPSTREAM.json'])
  assert.equal(read(join(pack, 'README.md')), local)
  assert.equal(update().revision, second)
  assert.equal(read(join(pack, 'local.md')), 'Team-owned notes\n')
  assert.equal(git(team, 'diff', '--cached', '--name-only'), '')
  const release = commit(team, 'import update')
  git(desk, 'pull', '--ff-only')
  assert.equal(read(file), local.replace('Last', 'New'))
  assert.deepEqual(cli('status', '--from', clone), {revision: second, changes: ['README.md']})
  run(clone, process.execPath, ['--test'])
  assert.deepEqual(update().changed, [])

  put(join(folder, 'README.md'), 'Upstream\nA\nB\nC\nD\nNew\n')
  put(join(folder, 'guide.md'), 'New guide\n')
  commit(source, 'overlapping change')
  assert.throws(() => update(), /Resolve local and incoming changes to README.md/)
  assert.equal(git(team, 'status', '--porcelain'), '')
  assert.equal(cli('status', '--from', clone).revision, second)

  git(team, 'revert', '--no-edit', release)
  git(desk, 'pull', '--ff-only')
  assert.equal(read(file), local)
  assert.equal(cli('status', '--from', clone).revision, first)
  assert.equal(read(join(clone, 'local.md')), 'Team-owned notes\n')
  run(clone, process.execPath, ['--test'])
})

test('a hand-merged file survives the next independent update', t => {
  const {root, git, cli, commit, source, folder, exportTo, run} = lab(t)
  const pack = join(root, 'consumer')
  exportTo(pack)
  git(pack, 'init', '-q')
  const guide = join(pack, 'README.md')
  const upstream = join(folder, 'README.md')
  const update = (...args) => cli('update', '--repo', source, '--from', pack, '--rev', 'HEAD', ...args)
  put(guide, read(guide).replace('First', 'Team'))
  commit(pack, 'local title')
  put(upstream, read(upstream).replace('First', 'Source'))
  put(join(folder, 'guide.md'), 'Use locally\n')
  const revision = commit(source, 'new title and guide')
  assert.throws(update, /Resolve local and incoming changes to README.md/)
  put(guide, read(guide).replace('Team', 'Source for Team'))
  commit(pack, 'choose the combined wording')
  for (const path of ['missing.md', 'UPSTREAM.json', 'LICENSE']) {
    assert.throws(() => update('--resolved', path), /Expected a changed workflow file/)
  }
  const preview = update('--preview', '--resolved', 'README.md')
  assert.deepEqual(preview.resolved, ['README.md'])
  assert.deepEqual(preview.changed, ['guide.md', 'UPSTREAM.json'])
  assert.equal(update('--resolved', 'README.md').revision, revision)
  assert.equal(read(join(pack, 'guide.md')), 'Use locally\n')
  commit(pack, 'accept update')
  put(upstream, read(upstream).replace('Last', 'New ending'))
  commit(source, 'later edit')
  update()
  assert.match(read(guide), /^Source for Team[\s\S]*New ending/)
  run(pack, process.execPath, ['--test'])
})

test('changed file selection handles removal, addition and local collisions', t => {
  const {root, git, cli, commit, source, folder, manifest, save, exportTo, run} = lab(t)
  const pack = join(root, 'consumer')
  exportTo(pack)
  git(pack, 'init', '-q')
  commit(pack, 'selection')
  manifest.requires = ['next.md']
  save()
  put(join(folder, 'next.md'), 'Read locally after migration\n')
  const example = join(folder, 'fix/example.test.mjs')
  put(example, read(example).replace('../guide.md', '../next.md'))
  commit(source, 'replacement')
  const update = () => cli('update', '--repo', source, '--rev', 'HEAD', '--from', pack)
  put(join(pack, 'next.md'), 'Local\n')
  assert.throws(update, /Uncommitted selection paths[\s\S]*next.md/)
  assert.equal(read(join(pack, 'guide.md')), 'Read locally\n')
  rmSync(join(pack, 'next.md'))
  update()
  assert.equal(read(join(pack, 'next.md')), 'Read locally after migration\n')
  assert.ok(!readdirSync(pack).includes('guide.md'))
  run(pack, process.execPath, ['--test'])
})

test('a later revert can recover edits committed separately from the import', t => {
  const {root, git, cli, commit, source, folder, exportTo} = lab(t)
  const pack = join(root, 'consumer')
  exportTo(pack)
  git(pack, 'init', '-q')
  commit(pack, 'selection')
  put(join(folder, 'guide.md'), 'Updated locally\n')
  commit(source, 'refresh')
  const update = (...args) => cli('update', '--repo', source, '--from', pack, '--rev', 'HEAD', ...args)
  const file = join(pack, 'README.md')
  put(file, 'Work in progress\n')
  assert.throws(() => update('--preview'), /Uncommitted selection paths/)
  git(pack, 'add', 'README.md')
  assert.throws(update, /Uncommitted selection paths/)
  assert.equal(read(join(pack, 'guide.md')), 'Read locally\n')
  commit(pack, 'keep local wording')
  put(join(pack, 'other.md'), 'Unrelated\n')
  update()
  assert.equal(read(join(pack, 'other.md')), 'Unrelated\n')
  git(pack, 'commit', '-qam', 'import tracked updates')
  git(pack, 'revert', '--no-edit', 'HEAD')
  assert.equal(read(file), 'Work in progress\n')
  assert.equal(read(join(pack, 'guide.md')), 'Read locally\n')
})

test('a case-only source rename leaves the original selection intact', t => {
  const {root, git, cli, commit, source, folder, manifest, save, first, exportTo} = lab(t)
  const pack = join(root, 'consumer')
  exportTo(pack)
  git(pack, 'init', '-q')
  commit(pack, 'selection')
  git(folder, 'mv', 'guide.md', 'temporary.md')
  git(folder, 'mv', 'temporary.md', 'Guide.md')
  manifest.requires = ['Guide.md']
  save()
  commit(source, 'change only the case')
  assert.throws(() => cli('update', '--repo', source, '--rev', 'HEAD', '--from', pack), /Case-only rename/)
  assert.deepEqual(cli('status', '--from', pack), {revision: first, changes: []})
  assert.equal(git(pack, 'status', '--porcelain'), '')
})

test('CRLF, forced colors and external diff preferences leave updates usable', t => {
  const {root, source, folder, git, commit, exportTo, cli} = lab(t)
  const project = join(root, 'project')
  exportTo(project)
  git(project, 'init', '-q')
  commit(project, 'adopt')
  const pack = join(root, 'exported')
  git(root, 'clone', '-q', '--config', 'core.autocrlf=true', project, pack)
  const guide = join(pack, 'guide.md')
  assert.equal(read(guide), 'Read locally\r\n')
  assert.equal(git(pack, 'status', '--porcelain'), '')
  assert.deepEqual(cli('status', '--from', pack).changes, [])
  put(join(folder, 'guide.md'), 'Updated locally\n')
  commit(source, 'refresh')
  put(join(root, 'empty.gitconfig'), '[color]\n  ui = always\n[diff]\n  external = missing-diff-tool\n')
  cli('update', '--repo', source, '--from', pack, '--rev', 'HEAD', '--preview')
  cli('update', '--repo', source, '--from', pack, '--rev', 'HEAD')
  assert.equal(read(guide).trim(), 'Updated locally')
  assert.deepEqual(cli('status', '--from', pack, '--repo', source).changes, [])
})

test('zero context preferences preserve middle-line updates', t => {
  const {root, source, folder, env, git, commit, exportTo, cli} = lab(t)
  const pack = join(root, 'project')
  exportTo(pack)
  git(pack, 'init', '-q')
  commit(pack, 'adopt')
  const page = join(folder, 'README.md')
  put(page, read(page).replace('B\nC', 'B\nMiddle'))
  commit(source, 'edit a middle line')
  put(join(root, 'empty.gitconfig'), '[diff]\n  context = 0\n')
  cli('update', '--repo', source, '--from', pack, '--rev', 'HEAD', '--preview')
  env.GIT_DIFF_OPTS = '--unified=0'
  cli('update', '--repo', source, '--from', pack, '--rev', 'HEAD')
  assert.equal(read(join(pack, 'README.md')), read(page))
})

test('incomplete selections and invalid import receipts fail before writing', t => {
  const {root, source, cli, manifest, save, commit, exportTo} = lab(t)
  const pack = join(root, 'copy')
  exportTo(pack)
  const out = join(root, 'new')
  for (const [file, error] of [
    ['missing.md', /Missing regular file/], ['../AGENTS.md', /Invalid workflow path/],
    ['README.md', /Duplicate/], ['readme.md', /Duplicate/], ['D:/data', /Invalid workflow path/],
  ]) {
    manifest.requires = [file]
    save()
    commit(source, 'test invalid selection')
    assert.throws(() => cli('export', '--repo', source, '--rev', 'HEAD', '--out', out), error)
    assert.ok(!readdirSync(root).includes('new'))
  }
  const receipt = join(pack, 'UPSTREAM.json')
  const metadata = JSON.parse(read(receipt))
  metadata.files.LICENSE = 'wrong'
  put(receipt, JSON.stringify(metadata))
  assert.throws(() => cli('update', '--repo', source, '--rev', 'HEAD', '--from', pack), /metadata differs/)
})

test('a Windows clone preserves the Linux restore script in an engineering home', t => {
  const {root, source, git, commit, cli, manifest} = lab(t)
  const ops = join(source, 'packages', 'ops')
  const script = 'migration/restore.sh'
  put(join(ops, 'workflow.json'), JSON.stringify({...manifest, id: 'ops', requires: [script]}))
  put(join(ops, 'README.md'), 'Guide\n')
  put(join(ops, script), '#!/bin/sh\nset -eu\n')
  put(join(ops, 'fix/README.md'), 'Example\n')
  put(join(ops, 'fix/example.test.mjs'), 'export {}\n')
  const revision = commit(source, 'include Linux rehearsal')
  const home = join(root, 'mixed')
  cli('export', '--repo', source, '--rev', revision, '--out', home, '--home',
    '--package', 'sdlc', '--package', 'ops')
  git(home, 'init', '-q')
  commit(home, 'adopt the home')
  const desk = join(root, 'colleague')
  git(root, 'clone', '-q', '--no-local', '--config', 'core.autocrlf=true', home, desk)
  assert.equal(read(join(desk, 'ops', script)), '#!/bin/sh\nset -eu\n')
  assert.equal(read(join(desk, 'ops/README.md')), 'Guide\r\n')
  assert.equal(git(desk, 'status', '--porcelain'), '')
  const raw = join(root, 'raw ops')
  cli('export', '--repo', source, '--rev', revision, '--out', raw, '--package', 'ops')
  assert.ok(!readdirSync(raw).includes('.gitattributes'))
})

test('optional packages coexist and update independently', t => {
  const {root, source, folder, git, commit, cli, manifest, first} = lab(t)
  for (const id of ['sdlc-full', 'technologies', 'ops']) {
    const dir = join(source, 'packages', id)
    put(join(dir, 'workflow.json'), JSON.stringify({...manifest, id}))
    put(join(dir, 'README.md'), id + '\n')
    put(join(dir, 'guide.md'), 'Guide\n')
    put(join(dir, 'fix/README.md'), 'Example\n')
    put(join(dir, 'fix/example.test.mjs'), 'export {}\n')
  }
  const additional = commit(source, 'additional packages')
  put(join(folder, 'guide.md'), 'Later default guide\n')
  const later = commit(source, 'later default')
  const home = join(root, 'combined')
  const exported = cli('export', '--repo', source, '--rev', 'HEAD', '--out', home, '--home',
    '--package', 'sdlc', '--package', 'sdlc-full@' + additional, '--package', 'technologies', '--package', 'ops')
  assert.deepEqual(exported, {packages: ['sdlc', 'sdlc-full', 'technologies', 'ops'].map(id => ({
    id, revision: id === 'sdlc-full' ? additional : later, directory: join(home, id),
    count: Object.keys(JSON.parse(read(join(home, id, 'UPSTREAM.json'))).files).length + 1,
  }))})
  assert.equal(JSON.parse(read(join(home, 'sdlc/UPSTREAM.json'))).revision, later)
  assert.equal(JSON.parse(read(join(home, 'sdlc-full/UPSTREAM.json'))).revision, additional)
  assert.match(read(join(home, 'AGENTS.md')), /README.md#other-selected-workflows/)
  const page = read(join(home, 'README.md'))
  for (const id of ['sdlc-full', 'technologies', 'ops']) {
    assert.match(page, new RegExp('\\]\\(' + id + '/README.md\\)'))
    assert.equal(JSON.parse(read(join(home, id, 'UPSTREAM.json'))).source, 'packages/' + id + '/')
    assert.deepEqual(cli('status', '--from', join(home, id), '--repo', source).changes, [])
  }
  const standalone = join(root, 'raw')
  const single = cli('export', '--repo', source, '--rev', 'HEAD', '--out', standalone, '--package', 'ops')
  assert.deepEqual(single, {revision: later, directory: standalone, count: exported.packages[3].count})
  assert.equal(read(join(standalone, 'README.md')), 'ops\n')
  const singleHome = join(root, 'single')
  cli('export', '--repo', source, '--rev', 'HEAD', '--out', singleHome, '--home', '--package', 'ops')
  assert.match(read(join(singleHome, 'AGENTS.md')), /ops\/README.md/)
  git(home, 'init', '-q')
  commit(home, 'adopt')
  put(join(home, 'personal.md'), 'Personal\n')
  commit(home, 'personal notes')
  const old = read(join(home, 'sdlc', 'UPSTREAM.json'))
  put(join(source, 'packages/ops/guide.md'), 'Updated\n')
  commit(source, 'update ops')
  cli('update', '--repo', source, '--rev', 'HEAD', '--from', join(home, 'ops'))
  assert.equal(read(join(home, 'ops/guide.md')), 'Updated\n')
  assert.equal(read(join(home, 'sdlc', 'UPSTREAM.json')), old)
  assert.equal(read(join(home, 'personal.md')), 'Personal\n')
  const imported = commit(home, 'import ops')
  put(join(home, 'ops/guide.md'), 'Local\n')
  commit(home, 'local ops edit')
  put(join(source, 'packages/ops/guide.md'), 'Incoming\n')
  commit(source, 'conflicting ops edit')
  assert.throws(() => cli('update', '--repo', source, '--rev', 'HEAD', '--from', join(home, 'ops')), /Resolve local and incoming changes/)
  assert.equal(read(join(home, 'ops/guide.md')), 'Local\n')
  assert.equal(read(join(home, 'sdlc', 'UPSTREAM.json')), old)
  git(home, 'revert', '--no-edit', 'HEAD')
  git(home, 'revert', '--no-edit', imported)
  assert.equal(read(join(home, 'ops/guide.md')), 'Guide\n')
  assert.equal(read(join(home, 'sdlc', 'UPSTREAM.json')), old)
  assert.equal(read(join(home, 'personal.md')), 'Personal\n')
  const bad = join(root, 'bad')
  assert.throws(() => cli('export', '--repo', source, '--rev', 'HEAD', '--out', bad, '--package', 'ops@HEAD'), /full Git object ID/)
  const missing = 'e'.repeat(first.length)
  assert.throws(() => cli('export', '--repo', source, '--rev', 'HEAD', '--out', bad, '--home',
    '--package', 'sdlc', '--package', 'ops@' + missing), new RegExp('ops@' + missing))
  assert.ok(!readdirSync(root).includes('bad'))
  assert.throws(() => cli('export', '--repo', source, '--rev', first, '--out', bad, '--home', '--package', 'sdlc', '--package', 'ops'), /Missing regular file/)
  assert.ok(!readdirSync(root).includes('bad'))
  assert.throws(() => cli('export', '--repo', source, '--rev', 'HEAD', '--out', bad, '--package', 'ops', '--package', 'sdlc'), /Multiple packages require --home/)
})
