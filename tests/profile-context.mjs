import assert from 'node:assert/strict'
import {execFileSync, spawnSync} from 'node:child_process'
import {copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, renameSync, writeFileSync} from 'node:fs'
import {join, resolve} from 'node:path'
import test from 'node:test'
import {fileURLToPath, pathToFileURL} from 'node:url'

const root = fileURLToPath(new URL('../', import.meta.url))
const read = file => readFileSync(file, 'utf8')
const tool = join(root, 'scripts', 'export-profile.ps1')
const state = join(root, 'scripts', 'profile-state.mjs')
const spec = JSON.parse(read(join(root, 'scripts', 'profile-catalog.json')))
const {targets} = JSON.parse(read(join(root, 'config', 'manifest.json')))
const sandbox = mkdtempSync(join(resolve(process.argv[2]), 'catalog test '))

function build(label, context, ...options) {
  const out = join(sandbox, label)
  const receipt = execFileSync('pwsh', ['-NoProfile', '-File', tool, '-OutputDirectory', out,
    '-Profile', 'Contextual', '-Context', context, '-NativeLayout', ...options], {encoding: 'utf8'}).trim()
  assert.equal(receipt, join(out, 'profile.json'))
  return {...JSON.parse(read(receipt)), out, receipt}
}

function inspect(receipt, name, status = 0) {
  const result = spawnSync(process.execPath, [state, 'inspect', '--receipt', receipt, '--target', name],
    {encoding: 'utf8'})
  assert.ifError(result.error)
  assert.equal(result.status, status, result.stderr + result.stdout)
  return JSON.parse(result.stdout)
}

const source = build('source', 'source')
const full = build('all', 'all')

test('each mapped skill has one group and every referenced skill exists', () => {
  const skills = [...new Set(Object.values(targets).flatMap(client => client.skills))]
  assert.deepEqual(Object.values(spec.groups).flat().sort(), skills.sort())
  for (const groups of Object.values(spec.contexts)) {
    for (const group of groups) assert.ok(Object.hasOwn(spec.groups, group), group)
  }
  for (const key of [...spec.always, ...Object.keys(spec.adapters), ...Object.keys(spec.requires),
    ...Object.values(spec.requires).flat()]) assert.ok(skills.includes(key), key)
})

for (const [name, client] of Object.entries(targets)) {
  test(name + ' retains live routing, client-specific adapters and a smaller source catalog', async () => {
    const current = source.targets[name]
    const home = join(source.out, current.directory)
    const folder = join(home, client.skillsDestination ?? 'skills')
    const visible = readdirSync(folder).filter(key => existsSync(join(folder, key, 'SKILL.md')))
    assert.deepEqual(visible.sort(), [...current.skills].sort())
    assert.ok(current.summaryBytes.visible < current.summaryBytes.mapped)
    assert.equal(current.campaign, false)
    for (const key of [...spec.always, ...spec.groups.git]) assert.ok(visible.includes(key))
    for (const key of ['orchestrate-work-campaigns', 'compare-code', 'shared-term']) assert.ok(!visible.includes(key))
    assert.deepEqual(full.targets[name].skills, client.skills)
    assert.equal(full.targets[name].summaryBytes.visible, current.summaryBytes.mapped)
    const previous = read(join(full.out, full.targets[name].directory, client.instructions.destination))
    const instructions = read(join(home, current.instructions))
    for (const marker of ['Standalone implementation anchored', 'Follow repo gates', 'On GitLab run glab']) {
      const expected = previous.split('\n').find(line => line.includes(marker))
      assert.ok(expected && instructions.includes(expected), marker)
    }
    assert.ok(!instructions.includes('Start delivery campaign'))
    assert.ok(!instructions.includes('interactive comparisons'))
    assert.deepEqual(current.hooks, full.targets[name].hooks)
    const result = inspect(source.receipt, name)
    assert.equal(result.context.name, 'source')
    assert.equal(result.context.catalogMatches, true)
    assert.deepEqual(result.context.adapters, current.adapters)
    assert.deepEqual(result.context.unavailable, current.unavailable)

    const panel = await import(pathToFileURL(join(folder, 'cross-agent-review', 'scripts', 'panel-clients.mjs')))
    const env = {[client.homeEnvironmentVariable]: home}
    assert.equal(panel.hasClaudeRunner(env, home), client.skills.includes('claude-runner'))
    for (const [key, file] of Object.entries(current.adapters)) {
      assert.ok(!visible.includes(key) && existsSync(join(folder, key, file)))
      assert.ok(Object.hasOwn(current.files, [client.skillsDestination ?? 'skills', key, file].join('/')))
    }
  })
}

test('Copilot can parse descriptions containing a colon without changing the displayed text', () => {
  const file = 'skills/codex-app-review/SKILL.md'
  const line = read(join(root, file)).split(/\r?\n/).find(row => row.startsWith('description: '))
  const scalar = line.slice('description: '.length)
  const expected = scalar.startsWith("'") ? scalar.slice(1, -1).replaceAll("''", "'") : scalar
  const output = read(join(full.out, 'copilot', file))
  assert.ok(output.includes("description: '" + expected.replaceAll("'", "''") + "'"))
})

test('campaign and comparison text follow available procedures', () => {
  for (const context of ['campaign', 'review', 'interface']) {
    const {out, targets: selected} = build(context, context)
    for (const current of Object.values(selected)) {
      const instructions = read(join(out, current.directory, current.instructions))
      assert.equal(current.campaign, context === 'campaign')
      assert.equal(instructions.includes('Start delivery campaign'), current.campaign)
      for (const key of ['orchestrate-work-campaigns', 'execute-campaign-work-item']) {
        assert.equal(current.skills.includes(key), current.campaign)
      }
      assert.equal(instructions.includes('interactive comparisons'), context !== 'campaign')
      assert.equal(instructions.includes('compare-screenshots'), context === 'interface')
    }
  }
})

test('comparison hints follow single extras, dependency expansion and combined choices', () => {
  for (const [extra, expected] of [
    ['compare-code', '`compare-code`'],
    ['compare-screenshots', '`compare-screenshots`'],
    ['ux-review', '`compare-screenshots`'],
    ['review-by-change', '`compare-code` and `review-by-change`'],
  ]) {
    const {out, targets: {codex}} = build('extra-' + extra, 'source', '-Target', 'Codex', '-IncludeSkill', extra)
    const text = read(join(out, codex.directory, codex.instructions))
    assert.ok(text.includes('evidence, ' + expected + ' for interactive comparisons, `modernize-pr`'), extra)
  }
  const all = full.targets.codex
  const body = read(join(full.out, all.directory, all.instructions))
  assert.ok(body.includes('`compare-code`, `compare-screenshots` and `review-by-change` for interactive comparisons,'))
})

test('comparison routing reports changed and duplicate source clauses', () => {
  for (const edit of ['$source.Replace("interactive comparisons", "interactive inspection")', '$source + $source']) {
    const script = [
      '$ErrorActionPreference = "Stop"',
      '. ./scripts/ProfileContext.ps1',
      '$source = Get-Content -Raw -LiteralPath ./global/shared.md',
      '$selected = [pscustomobject]@{ Campaign = $true; Visible = @("compare-code") }',
      'Get-ContextInstructions (' + edit + ') $selected',
    ].join('\n')
    const result = spawnSync('pwsh', ['-NoProfile', '-Command', script], {cwd: root, encoding: 'utf8'})
    assert.ifError(result.error)
    assert.notEqual(result.status, 0)
    assert.match(result.stderr, /Expected one comparison clause/)
  }
})

test('dependency closure handles cycles, unavailable mappings and manual additions', () => {
  const {targets: selected} = build('extra', 'planning', '-IncludeSkill', 'execute-campaign-work-item')
  for (const [name, current] of Object.entries(selected)) {
    assert.equal(current.campaign, true)
    assert.ok(current.skills.includes('orchestrate-work-campaigns'))
    assert.equal(current.skills.length, new Set(current.skills).size)
    assert.deepEqual(current.includeSkill, ['execute-campaign-work-item'])
    assert.equal(current.unavailable.includes('deep-research'), !targets[name].skills.includes('deep-research'))
    assert.equal(current.skills.includes('claude-runner'), targets[name].skills.includes('claude-runner'))
  }
  const bad = join(sandbox, 'bad')
  const attempt = spawnSync('pwsh', ['-NoProfile', '-File', tool, '-OutputDirectory', bad,
    '-Profile', 'Contextual', '-IncludeSkill', 'missing-skill'], {encoding: 'utf8'})
  assert.notEqual(attempt.status, 0)
  assert.match(attempt.stderr, /Unknown skill/)
  assert.equal(existsSync(bad), false)
})

test('a missing adapter or missing binding still fails the receipt audit', () => {
  const folder = join(source.out, 'codex')
  const entry = 'skills/claude-runner/scripts/Invoke-ClaudeRunner.ps1'
  const path = join(folder, entry)
  renameSync(path, path + '.old')
  assert.ok(inspect(source.receipt, 'codex', 1).changed.some(row => row.file === entry && row.state === 'missing'))
  renameSync(path + '.old', path)
  assert.ok(inspect(source.receipt, 'codex').clean)
  const receipt = JSON.parse(read(source.receipt))
  delete receipt.targets.codex.adapters['claude-runner']
  const copy = join(source.out, 'changed.json')
  writeFileSync(copy, JSON.stringify(receipt))
  const missing = spawnSync(process.execPath, [state, 'inspect', '--receipt', copy, '--target', 'codex'], {encoding: 'utf8'})
  assert.equal(missing.status, 2)
  assert.match(missing.stderr, /Missing executable adapter: claude-runner/)
})

test('a previous selection can run when a newer catalog moves a helper', () => {
  const checkout = join(sandbox, 'other checkout')
  const scripts = join(checkout, 'scripts')
  mkdirSync(scripts, {recursive: true})
  mkdirSync(join(checkout, 'config'))
  const tool = join(scripts, 'profile-state.mjs')
  copyFileSync(state, tool)
  copyFileSync(join(root, 'config', 'manifest.json'), join(checkout, 'config', 'manifest.json'))
  const options = ['--receipt', source.receipt, '--target', 'codex']
  const audit = () => JSON.parse(execFileSync(process.execPath, [tool, 'inspect', ...options]))
  assert.equal(audit().context.catalogMatches, null)
  const changed = structuredClone(spec)
  changed.adapters['claude-runner'] = 'moved.ps1'
  writeFileSync(join(scripts, 'profile-catalog.json'), JSON.stringify(changed))
  const result = audit()
  assert.equal(result.context.catalogMatches, false)
  assert.equal(result.clean, true)
  const selected = execFileSync(process.execPath, [tool, 'run', ...options, '--', process.execPath, '-p',
    'process.env.CODEX_HOME'], {encoding: 'utf8'})
  assert.equal(selected.trim(), join(source.out, 'codex'))
})
