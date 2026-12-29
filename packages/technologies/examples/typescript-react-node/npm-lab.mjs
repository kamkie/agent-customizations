import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { join, resolve } from 'node:path'

const [npmPath, outputDirectory, ...extra] = process.argv.slice(2)
if (!npmPath || !outputDirectory || extra.length || !existsSync(npmPath)) {
  throw new Error('Usage: node npm-lab.mjs /path/to/npm-cli.js /existing/scratch')
}

const npmCli = resolve(npmPath)
const root = mkdtempSync(join(resolve(outputDirectory), 'npm-'))
console.log('Lab directory:', root, 'Node:', process.version)

function npm(cwd, args, expectedError) {
  const cmd = [
    npmCli, ...args, '--ignore-scripts', '--no-fund', '--no-audit', '--offline',
    '--strict-peer-deps', '--legacy-peer-deps=false', '--cache', join(root, 'cache'),
  ]
  const { status, stdout, stderr, error } = spawnSync(process.execPath, cmd, {
    cwd, encoding: 'utf8', timeout: 60_000,
  })
  if (error) throw error
  console.log(args.join(' '), 'exit=' + status, stdout.trim(), stderr.trim())
  if (expectedError) {
    assert.equal(status, 1)
    assert.match(stderr, expectedError)
  } else {
    assert.equal(status, 0)
  }
  return stdout
}

function savePackage(directory, manifest, main) {
  mkdirSync(directory, { recursive: true })
  writeFileSync(join(directory, 'package.json'), JSON.stringify(manifest, null, 2) + '\n')
  if (main) writeFileSync(join(directory, 'index.cjs'), main)
}

const appDeps = (name, major) => 'file:../' + name + '-' + major + '.0.0.tgz'
const load = app => createRequire(join(app, 'package.json'))
const readLock = app => readFileSync(join(app, 'package-lock.json'), 'utf8')

function pack(name, major, main, additions = {}) {
  const directory = join(root, name + major)
  savePackage(directory, { name, version: major + '.0.0', main: 'index.cjs', ...additions }, main)
  npm(directory, ['pack', '--silent', '--pack-destination', root])
}

function setup(name, dependencies, lock) {
  const app = join(root, name)
  savePackage(app, { name: 'lab-app', version: '1.0.0', private: true, dependencies })
  if (lock) writeFileSync(join(app, 'package-lock.json'), lock)
  return app
}

function freeze(app) {
  const lock = readLock(app)
  npm(app, ['ci'])
  assert.equal(readLock(app), lock)
  return JSON.parse(lock).packages
}

npm(root, ['--version'])
for (const major of [1, 2]) {
  const value = 'v' + major
  const leaf = 'module.exports = () => "' + value + '";\n'
  pack('lab-leaf', major, leaf)
  const parent = join(root, 'lab-parent' + major)
  savePackage(join(parent, 'node_modules/lab-leaf'), {
    name: 'lab-leaf', version: major + '.0.0', main: 'index.cjs',
  }, leaf)
  pack('lab-parent', major, 'module.exports = () => require("lab-leaf")();\n', {
    dependencies: { 'lab-leaf': major + '.0.0' },
    bundleDependencies: ['lab-leaf'],
  })
  pack('lab-host', major, 'exports.render' + major + ' = () => "' + value + '";\n')
  pack('lab-plugin', major, 'module.exports = () => require("lab-host").render' + major + '();\n', {
    peerDependencies: { 'lab-host': '^' + major + '.0.0' },
  })
}

for (const parent of [1, 2]) {
  const app = setup('bundled-' + parent, {
    'lab-leaf': appDeps('lab-leaf', 2),
    'lab-parent': appDeps('lab-parent', parent),
  })
  npm(app, ['install', '--package-lock-only'])
  const tree = freeze(app)
  const nested = 'node_modules/lab-parent/node_modules/lab-leaf'
  assert.equal(tree['node_modules/lab-leaf'].version, '2.0.0')
  assert.equal(tree[nested].version, parent + '.0.0')
  assert.equal(tree[nested].inBundle, true)
  npm(app, ['ls', 'lab-leaf', '--all'])
  assert.match(npm(app, ['explain', 'lab-leaf']), /node_modules[/\\]lab-parent[/\\]node_modules[/\\]lab-leaf/)
  assert.equal(load(app)('lab-leaf')(), 'v2')
  assert.equal(load(app)('lab-parent')(), 'v' + parent)
}

const peers = (host, plugin) => ({
  'lab-host': appDeps('lab-host', host),
  'lab-plugin': appDeps('lab-plugin', plugin),
})
function verifyPeer(app, major) {
  const tree = freeze(app)
  for (const name of ['lab-host', 'lab-plugin']) {
    assert.equal(tree['node_modules/' + name].version, major + '.0.0')
  }
  npm(app, ['ls', '--all'])
  assert.equal(load(app)('lab-plugin')(), 'v' + major)
}

const baseline = setup('baseline', peers(1, 1))
npm(baseline, ['install', '--package-lock-only'])
verifyPeer(baseline, 1)
const oldLock = readLock(baseline)

const pluginOnly = setup('plugin-only', peers(1, 2), oldLock)
npm(pluginOnly, ['install', '--package-lock-only'], /ERESOLVE/)
assert.equal(readLock(pluginOnly), oldLock)

const grouped = setup('grouped', peers(2, 2), oldLock)
npm(grouped, ['ci'], /EUSAGE[\s\S]*in sync/)
assert.equal(readLock(grouped), oldLock)
npm(grouped, ['install', '--package-lock-only'])
verifyPeer(grouped, 2)
verifyPeer(setup('rollback', peers(1, 1), oldLock), 1)
console.log('Verified bundled copies, peer conflict, frozen install and rollback')
