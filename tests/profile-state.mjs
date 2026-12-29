import assert from 'node:assert/strict'
import {execFile, execFileSync, spawnSync} from 'node:child_process'
import {copyFileSync, cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, symlinkSync, unlinkSync, writeFileSync} from 'node:fs'
import {dirname, join, resolve} from 'node:path'
import test from 'node:test'
import {fileURLToPath} from 'node:url'
import {promisify} from 'node:util'

const temp = mkdtempSync(join(resolve(process.argv[2]), 'profile state '))
const exporter = fileURLToPath(new URL('../scripts/export-profile.ps1', import.meta.url))
const tool = fileURLToPath(new URL('../scripts/profile-state.mjs', import.meta.url))
const run = promisify(execFile)

async function build(profile, folder = profile) {
  const out = join(temp, folder)
  const {stdout} = await run('pwsh', ['-NoProfile', '-File', exporter,
    '-OutputDirectory', out, '-NativeLayout', '-Profile', profile])
  assert.equal(stdout.trim(), join(out, 'profile.json'))
  return join(out, 'profile.json')
}

function cli(code, ...args) {
  const child = spawnSync(process.execPath, [tool, ...args], {encoding: 'utf8'})
  assert.ifError(child.error)
  assert.equal(child.status, code, child.stdout + child.stderr)
  return code === 2 ? child.stderr : JSON.parse(child.stdout)
}

const inspect = (receipt, name, code = 0, ...args) =>
  cli(code, 'inspect', '--receipt', receipt, '--target', name, ...args)
const [base, next, team, empty] = await Promise.all(
  ['Compatibility', 'WithoutClosing', 'Team', 'ProjectOnly'].map(profile => build(profile)))

test('independent selection, comparison, and reversal preserve the old generation', () => {
  for (const target of ['codex', 'claude', 'copilot', 'antigravity']) {
    const original = inspect(base, target)
    const result = inspect(next, target, 0, '--previous', base)
    assert.equal(result.catalogMatches, true)
    assert.ok(result.delta.changed.some(key => /closeout-merged-pr\/SKILL\.md$/.test(key)))
    const omitted = result.delta.omitted.filter(file => file.includes('closing-phrase'))
    assert.equal(omitted.length, Number(['codex', 'claude'].includes(target)))
    const back = inspect(base, target, 0, '--previous', next)
    assert.deepEqual(back.delta.added, result.delta.omitted)
    assert.equal(back.receiptHash, original.receiptHash)
    assert.equal(inspect(empty, target, 0, '--previous', team).clean, true)
  }
})

test('old and edited homes reveal stale, retired and unrelated entries', () => {
  const home = join(temp, 'legacy')
  cpSync(join(temp, 'Compatibility', 'codex'), home, {recursive: true})
  const personal = join(home, 'notes.txt')
  writeFileSync(personal, 'mine')
  mkdirSync(join(home, 'skills', 'session-ledger'))
  const status = inspect(next, 'codex', 1, '--legacy-home', home, '--previous', base)
  assert.equal(status.ownership, 'unknown')
  assert.ok(status.changed.some(item => item.state === 'deselected' && item.file.includes('closing-phrase')))
  assert.ok(status.changed.some(item => item.state === 'retired' && item.file === 'skills/session-ledger'))
  assert.ok(status.hooks.some(item => item.id === 'closing-phrase-stop' && item.state === 'deselected-active'))
  assert.ok(!JSON.stringify(status).includes('notes.txt'))
  assert.equal(readFileSync(personal, 'utf8'), 'mine')
  assert.ok(inspect(base, 'codex', 1, '--legacy-home', home).hooks.some(item => item.state === 'wrong-binding'))
  const settings = join(home, 'hooks.json')
  writeFileSync(settings, '{')
  assert.ok(inspect(team, 'codex', 1, '--legacy-home', home).changed.some(item => item.state === 'unreadable-settings'))
})

test('unrelated client settings survive while hook changes stay visible', () => {
  const settings = join(temp, 'WithoutClosing', 'claude', 'settings.json')
  const original = readFileSync(settings)
  const data = JSON.parse(original)
  data.theme = 'dark'
  writeFileSync(settings, JSON.stringify(data))
  assert.deepEqual(inspect(next, 'claude').localSettings, ['settings.json'])
  data.hooks.Stop.length = 0
  writeFileSync(settings, JSON.stringify(data))
  const status = inspect(next, 'claude', 1)
  assert.ok(status.changed.some(item => item.state === 'modified'))
  assert.ok(status.hooks.some(item => item.state === 'wrong-binding'))
  assert.equal(JSON.parse(readFileSync(settings)).theme, 'dark')
  writeFileSync(settings, original)
  assert.equal(inspect(next, 'claude').clean, true)
})

test('child environments remain independent, including Antigravity discovery', async () => {
  const start = (receipt, name) => run(process.execPath, [tool, 'run', '--receipt', receipt,
    '--target', name, '--', process.execPath, '-p',
    'JSON.stringify([process.env.CODEX_HOME,process.env.HOME,process.env.ANTIGRAVITY_CONFIG_DIR])'])
  const saved = process.env.CODEX_HOME
  const children = await Promise.all([start(base, 'codex'), start(next, 'codex'), start(team, 'antigravity')])
  const [a, b, plugin] = children.map(child => JSON.parse(child.stdout))
  assert.equal(a[0], join(temp, 'Compatibility', 'codex'))
  assert.equal(b[0], join(temp, 'WithoutClosing', 'codex'))
  assert.equal(plugin[1], join(temp, 'Team', 'antigravity'))
  assert.equal(plugin[2], join(plugin[1], '.gemini', 'config'))
  assert.equal(process.env.CODEX_HOME, saved)
})

test('pins, changed user files, missing files and incomplete work are recoverable', () => {
  const args = ['--receipt', team, '--target', 'codex']
  const {receiptHash} = inspect(team, 'codex')
  assert.match(cli(2, 'inspect', ...args, '--expect', '0'.repeat(64)), /receipt changed/)
  const path = join(temp, 'Team', 'codex', 'AGENTS.md')
  const saved = path + '.old'
  renameSync(path, saved)
  assert.equal(inspect(team, 'codex', 1).changed[0].state, 'missing')
  writeFileSync(path, 'local')
  assert.equal(inspect(team, 'codex', 1).changed[0].state, 'modified')
  assert.match(cli(2, 'run', ...args, '--', process.execPath, '--version'), /profile drift/)
  assert.equal(readFileSync(path, 'utf8'), 'local')
  copyFileSync(saved, path)
  assert.equal(inspect(team, 'codex', 0, '--expect', receiptHash).clean, true)
  const pending = join(temp, '.profile-partial')
  mkdirSync(pending)
  assert.match(inspect(join(pending, 'profile.json'), 'codex', 2), /ENOENT/)
  const bad = JSON.parse(readFileSync(team))
  bad.targets.codex.files['../escape'] = receiptHash
  const invalid = join(temp, 'Team', 'invalid.json')
  writeFileSync(invalid, JSON.stringify(bad))
  assert.match(inspect(invalid, 'codex', 2), /Invalid receipt path/)
  assert.equal(inspect(base, 'codex').clean, true)
})

test('simultaneous writers publish exactly one complete directory', async () => {
  const outcomes = await Promise.allSettled([build('Team', 'race'), build('ProjectOnly', 'race')])
  const winners = outcomes.filter(item => item.status === 'fulfilled')
  assert.equal(winners.length, 1)
  for (const target of ['codex', 'claude', 'copilot', 'antigravity']) {
    assert.equal(inspect(winners[0].value, target).clean, true)
  }
})

test('a different checkout manifest does not invalidate the original generation', () => {
  const checkout = join(temp, 'changed mapping')
  const scripts = join(checkout, 'scripts')
  const config = join(checkout, 'config')
  mkdirSync(scripts, {recursive: true})
  mkdirSync(config)
  const alternate = join(scripts, 'profile-state.mjs')
  copyFileSync(tool, alternate)
  const manifest = JSON.parse(readFileSync(join(dirname(tool), '../config/manifest.json')))
  const client = manifest.targets.codex
  client.homeEnvironmentVariable = 'FUTURE_HOME'
  client.retiredSkills.push(client.skills.shift())
  client.retiredHooks.entries.push(client.hooks.entries.pop())
  writeFileSync(join(config, 'manifest.json'), JSON.stringify(manifest))
  const options = ['--receipt', base, '--target', 'codex']
  const result = JSON.parse(execFileSync(process.execPath, [alternate, 'inspect', ...options]))
  assert.equal(result.catalogMatches, false)
  assert.equal(result.clean, true)
  const command = [alternate, 'run', ...options, '--', process.execPath, '-p', 'process.env.CODEX_HOME']
  for (const drop of [false, true]) {
    if (drop) {
      delete manifest.targets.codex
      writeFileSync(join(config, 'manifest.json'), JSON.stringify(manifest))
    }
    const env = {...process.env, CODEX_HOME: join(temp, 'other generation')}
    assert.equal(execFileSync(process.execPath, command, {env, encoding: 'utf8'}).trim(), join(temp, 'Compatibility', 'codex'))
  }
  assert.match(inspect(base, 'absent', 2), /unavailable target/)
})

test('legacy comparison recognizes hooks at the other installation root', () => {
  const install = join(dirname(tool), 'install.ps1')
  const folder = join(temp, 'installed')
  const roots = ['codex', 'claude', 'copilot', 'antigravity'].flatMap(name => ['-' + name + 'Home', join(folder, name)])
  execFileSync('pwsh', ['-NoProfile', '-File', install, '-Target', 'All', ...roots,
    '-AllowNonMain', '-AllowDirty', '-Confirm:$false'], {stdio: 'pipe'})
  for (const name of ['codex', 'claude']) {
    const home = join(folder, name)
    const result = inspect(base, name, 0, '--legacy-home', home)
    assert.equal(result.clean, true)
    assert.equal(result.ownership, 'unknown')
    assert.deepEqual(result.localSettings, [])
    const file = join(home, name === 'codex' ? 'hooks.json' : 'settings.json')
    const settings = JSON.parse(readFileSync(file))
    settings.theme = 'night'
    writeFileSync(file, JSON.stringify(settings))
    assert.deepEqual(inspect(base, name, 0, '--legacy-home', home).localSettings, [name === 'codex' ? 'hooks.json' : 'settings.json'])
    settings.hooks.Stop[0].hooks[0].timeout++
    writeFileSync(file, JSON.stringify(settings))
    assert.equal(inspect(base, name, 1, '--legacy-home', home).changed[0].state, 'modified')
    if (process.platform === 'win32') assert.ok(inspect(base.toLowerCase(), name).clean)
  }
})

test('a command rooted at an alias resolves only while it names this home', t => {
  const alias = join(temp, 'alias parent')
  const original = join(temp, 'Compatibility')
  const legacy = join(temp, 'aliased install')
  cpSync(join(original, 'codex'), legacy, {recursive: true})
  const link = join(alias, 'codex')
  mkdirSync(alias)
  symlinkSync(legacy, link, process.platform === 'win32' ? 'junction' : 'dir')
  t.after(() => { if (existsSync(link)) unlinkSync(link) })
  const file = join(legacy, 'hooks.json')
  const settings = JSON.parse(readFileSync(file), (key, value) =>
    typeof value === 'string' ? value.replaceAll(join(original, 'codex'), link)
      .replaceAll(join(original, 'codex').replaceAll('\\', '/'), link.replaceAll('\\', '/')) : value)
  writeFileSync(file, JSON.stringify(settings))
  assert.deepEqual(inspect(base, 'codex', 0, '--legacy-home', legacy).localSettings, [])
  unlinkSync(link)
  assert.ok(inspect(base, 'codex', 1, '--legacy-home', legacy).hooks.some(item => item.state === 'wrong-binding'))
  symlinkSync(join(original, 'codex'), link, process.platform === 'win32' ? 'junction' : 'dir')
  assert.ok(inspect(base, 'codex', 1, '--legacy-home', legacy).hooks.some(item => item.state === 'wrong-binding'))
})

test('retired Antigravity handlers are visible even when the script is gone', () => {
  const directory = join(temp, 'legacy plugin')
  const bundle = join(directory, 'plugins', 'agent-customizations')
  mkdirSync(bundle, {recursive: true})
  for (const tail of ['', ' -ManagedHookId "session-ledger-stop"']) {
    const command = 'pwsh -File "./hooks/session-ledger/SessionLedger.Hook.ps1"' + tail
    const hooks = {'session-ledger': {Stop: [{type: 'command', command}]}}
    writeFileSync(join(bundle, 'hooks.json'), JSON.stringify(hooks))
    const result = inspect(empty, 'antigravity', 1, '--legacy-home', directory)
    assert.ok(result.hooks.some(item => item.id === 'session-ledger-stop' && item.state === 'retired-active'))
  }
})

test('an inaccessible ancestor is reported once, without claiming its children exist', t => {
  const directory = join(temp, 'links')
  const other = join(temp, 'other')
  mkdirSync(directory)
  mkdirSync(other)
  const link = join(directory, 'skills')
  symlinkSync(other, link, process.platform === 'win32' ? 'junction' : 'dir')
  t.after(() => unlinkSync(link))
  const result = inspect(empty, 'copilot', 1, '--legacy-home', directory)
  assert.deepEqual(result.changed, [{file: 'skills', state: 'blocked'}])
})

test('a Git-ignored input prevents attributing a build to a clean commit', () => {
  const directory = join(temp, 'source')
  mkdirSync(directory)
  for (const file of ['scripts/export-profile.ps1', 'scripts/AgentCustomization.Common.ps1',
    'config/manifest.json', 'global/shared.md']) {
    mkdirSync(join(directory, dirname(file)), {recursive: true})
    copyFileSync(join(dirname(tool), '..', file), join(directory, file))
  }
  writeFileSync(join(directory, '.gitignore'), 'skills/local-only.txt\n')
  const env = {...process.env, GIT_CONFIG_NOSYSTEM: '1', GIT_CONFIG_GLOBAL: join(temp, 'empty.gitconfig')}
  const git = (...args) => execFileSync('git', args, {cwd: directory, env, encoding: 'utf8'}).trim()
  git('init', '-q')
  git('add', '.')
  git('-c', 'user.name=Example', '-c', 'user.email=example@example.test', 'commit', '-qm', 'Fixture')
  const exportTeam = label => {
    const file = execFileSync('pwsh', ['-NoProfile', '-File', join(directory, 'scripts/export-profile.ps1'),
      '-Target', 'Codex', '-Profile', 'Team', '-OutputDirectory', join(temp, label)], {encoding: 'utf8', env})
    return JSON.parse(readFileSync(file.trim()))
  }
  assert.equal(exportTeam('tracked').sourceCommit, git('rev-parse', 'HEAD'))
  mkdirSync(join(directory, 'skills'))
  writeFileSync(join(directory, 'skills/local-only.txt'), 'local fixture')
  assert.equal(git('status', '--porcelain'), '')
  assert.equal(exportTeam('ignored').sourceCommit, null)
})
