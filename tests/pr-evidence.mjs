// Run the installed helpers from a different working directory on every target.
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'

const root = resolve(process.argv[2])
const cwd = join(root, 'comparison fixture')
mkdirSync(cwd)
process.chdir(cwd)
const git = (...args) => execFileSync('git', args, { encoding: 'utf8' }).trim()
git('init', '-q')
git('config', 'user.name', 'Test')
git('config', 'user.email', 'test@example.invalid')
git('config', 'commit.gpgsign', 'false')
function commit(text) {
  writeFileSync('input file.txt', text)
  writeFileSync('other.txt', text + 'outside scope')
  git('add', '.')
  git('commit', '-qm', 'Fixture')
  return git('rev-parse', 'HEAD')
}
const start = commit('old\n')
const head = commit('<script>injected()</script>\n& new\n')
const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=', 'base64')
writeFileSync('before.png', png)
png.writeUInt32BE(2, 16)
writeFileSync('wrong-size.png', png)

for (const home of ['codex', 'claude', 'copilot', 'antigravity/plugins/agent-customizations']) {
  const script = (skill, name) => join(root, home, 'skills', skill, 'scripts', name + '.mjs')
  const publisher = await import(pathToFileURL(script('publish-pr-evidence', 'publish')))
  assert.equal(typeof publisher.publish, 'function')
  function run(skill, ...args) {
    execFileSync(process.execPath, [script(skill, 'compare'), ...args], { stdio: 'pipe' })
  }
  run('compare-code', start, head, 'code.html', '<tour>', 'input file.txt')
  const code = readFileSync('code.html', 'utf8')
  assert.ok(code.includes('+&lt;script&gt;injected()&lt;/script&gt;'))
  assert.ok(code.includes('&lt;tour&gt;') && code.includes(start) && code.includes(head))
  assert.ok(code.includes('+2</b> −1') && !code.includes('outside scope'))
  assert.throws(() => run('compare-code', head, head, 'empty.html', 'Tour'), /No changes/)
  run('compare-screenshots', 'before.png', 'before.png', 'pair.html', '<old>', 'new', 'x & y')
  const pair = readFileSync('pair.html', 'utf8')
  assert.equal(pair.match(/src="data:image\/png;base64,/g).length, 2)
  assert.ok(pair.includes('&lt;old&gt;') && pair.includes('x &amp; y') && pair.includes('1 × 1'))
  assert.throws(() => run('compare-screenshots', 'before.png', 'wrong-size.png',
    'bad.html', 'old', 'new', 'View'), /same dimensions/)
  assert.throws(() => run('compare-screenshots', 'before.png', 'other.txt',
    'bad.html', 'old', 'new', 'View'), /Expected a PNG/)
}
