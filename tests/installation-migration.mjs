// Run from scripts/test.ps1. The caller owns and cleans the disposable parent.
import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {createHash} from 'node:crypto'
import {copyFileSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, statSync, writeFileSync} from 'node:fs'
import {dirname, join, relative, resolve} from 'node:path'
import {fileURLToPath, pathToFileURL} from 'node:url'

const repo = fileURLToPath(new URL('../', import.meta.url))
const root = mkdtempSync(join(resolve(process.argv[2]), 'migration '))
const bundle = 'plugins/agent-customizations'

// Consumer expectations independent of the manifest and status implementation.
// A dropped mapping can otherwise report zero drift on both fresh and old homes.
const common = [
  'clean-copy', 'closeout-merged-pr', 'compare-code', 'compare-screenshots',
  'convene-model-panel', 'cross-agent-review', 'dyslexia-friendly-formatter',
  'execute-campaign-work-item', 'explain-test', 'issue-triage', 'jira-closeout',
  'managed-jobs', 'modernize-pr', 'orchestrate-work-campaigns', 'publish-pr-evidence',
  'review-by-change', 'shape-product-decisions', 'shared-term', 'store-secret-from-dialog',
  'take-over-work',
]
const targets = [
  ['codex', 'AGENTS.md', 'CODEX_HOME',
    ['claude-runner', 'deep-research', 'lavish', 'teams-graph-connector', 'ux-review']],
  ['claude', 'CLAUDE.md', 'CLAUDE_CONFIG_DIR', ['codex-app-review', 'teams-graph-connector']],
  ['copilot', 'copilot-instructions.md', 'COPILOT_HOME', ['claude-runner', 'codex-app-review']],
  ['antigravity', bundle + '/rules/AGENTS.md', 'ANTIGRAVITY_CONFIG_DIR', ['claude-runner', 'codex-app-review']],
].map(([name, instructions, variable, extra]) => {
  const home = join(root, name)
  const skills = join(home, name === 'antigravity' ? bundle : '', 'skills')
  return {name, home, skills, variable, extra, instructions}
})
const args = targets.flatMap(({name, home}) => ['-' + name + 'Home', home])
const install = () => execFileSync('pwsh', [
  '-NoProfile', '-File', join(repo, 'scripts/install.ps1'), ...args, '-AllowDirty', '-AllowNonMain',
], {stdio: ['ignore', 'inherit', 'inherit']})
const hash = path => createHash('sha256').update(readFileSync(path)).digest('hex')

function snapshot() {
  const files = new Map()
  for (const {home} of targets) {
    for (const path of readdirSync(home, {recursive: true})) {
      const file = join(home, path)
      const stat = statSync(file, {bigint: true})
      files.set(relative(root, file), stat.isDirectory() ? null : [hash(file), stat.mtimeNs])
    }
  }
  return files
}

function checkInstructions({name, home, instructions}) {
  const parts = ['shared.md', 'agents/' + name + '.md'].map(path =>
    readFileSync(join(repo, 'global', path), 'utf8').replaceAll('\r\n', '\n').replace(/\n+$/, ''))
  const file = join(home, instructions)
  assert.equal(readFileSync(file, 'utf8'), parts.join('\n\n') + '\n', name + ' compiled instructions')
  console.log(name, instructions, hash(file))
}

async function checkConsumers({name, home, skills, variable, extra}) {
  const expected = [...common, ...extra]
  if (name === 'claude') expected.push('session-cost')
  assert.deepEqual(readdirSync(skills).sort(), expected.sort(), name + ' installed catalog')
  for (const skill of [...common, ...extra]) {
    assert.ok(statSync(join(skills, skill, 'SKILL.md')).isFile())
  }
  const review = join(skills, 'cross-agent-review/scripts')
  const controller = join(skills, 'managed-jobs/scripts/Invoke-ManagedJob.ps1')
  for (const file of [controller, join(review, 'Invoke-CrossAgentReview.ps1'), join(review, 'github-pr.mjs')]) {
    assert.ok(statSync(file).isFile())
  }
  const {hasClaudeRunner} = await import(pathToFileURL(join(review, 'panel-clients.mjs')))
  const empty = join(root, 'absent')
  assert.equal(hasClaudeRunner({}, empty), false, 'found runner outside selected homes')
  assert.equal(hasClaudeRunner({[variable]: home}, empty), name !== 'claude', name + ' runner lookup')

  if (name !== 'codex' && name !== 'claude') {
    const registrations = readdirSync(home, {recursive: true})
      .filter(path => /(^|[\\/])hooks\.json$/i.test(path))
    assert.deepEqual(registrations, [], name + ' unexpected hook registration file')
    return
  }
  const config = JSON.parse(readFileSync(join(home, name === 'codex' ? 'hooks.json' : 'settings.json')))
  const expectedHooks = [
    'SessionStart/managed-jobs-session-start', 'PreToolUse/managed-jobs-pre-tool-use',
    'Stop/managed-jobs-stop', 'Stop/closing-phrase-stop', 'SessionEnd/managed-jobs-session-end',
  ]
  if (name === 'claude') expectedHooks.push('StopFailure/managed-jobs-stop-failure')
  const registered = Object.entries(config.hooks).flatMap(([event, groups]) =>
    groups.flatMap(group => group.hooks.map(({command}) =>
      event + '/' + command.match(/-ManagedHookId "([^"]+)"$/)?.[1])))
  assert.deepEqual(registered.sort(), expectedHooks.sort(), name + ' hook registrations')
  const guard = join(skills, 'managed-jobs/scripts/ManagedJob.PreToolUseHook.ps1')
  const id = 'managed-jobs-pre-tool-use'
  const [handler] = config.hooks.PreToolUse.flatMap(group => group.hooks)
  assert.ok(handler.command.endsWith(`-File "${guard}" -ManagedHookId "${id}"`), handler.command)
  // The hook reads the command as data. The command itself is never executed.
  const result = execFileSync('pwsh', ['-NoProfile', '-File', guard, '-ManagedHookId', id], {
    input: JSON.stringify({tool_input: {command: 'npm run dev'}}),
    env: {...process.env, MANAGED_JOBS_ROOT: join(root, 'jobs', name), MANAGED_JOBS_GUARD_BARRIER: ''},
  })
  const {hookSpecificOutput} = JSON.parse(result)
  assert.equal(hookSpecificOutput?.permissionDecision, 'deny')
  assert.ok(hookSpecificOutput.permissionDecisionReason.includes(controller.replaceAll("'", "''")))
}

install()
const freshBackups = [...snapshot()].filter(([path, value]) => value && path.includes('customization-backups'))
assert.deepEqual(freshBackups, [], 'fresh install backed up files it just created')
for (const target of targets) {
  checkInstructions(target)
  await checkConsumers(target)
}

// Simulate an older installation. The files below include a skill that also
// owns a registered hook, and a single script registered for two events.
function registrations(config) {
  // Repairing one of the two Stop groups can move it to the end of the list.
  return {...config, hooks: {...config.hooks, Stop: new Set(config.hooks.Stop)}}
}

function checkUpgrade(file, {path, current, settings}) {
  if (settings) {
    assert.deepEqual(registrations(JSON.parse(readFileSync(file))), registrations(settings), 'repair ' + path)
  } else {
    assert.equal(hash(file), current, 'upgrade ' + path)
  }
}

const prior = new Map()
const unrelated = new Map()
const backups = new Map()
for (const {name, home, instructions} of targets) {
  backups.set(home, readdirSync(join(home, 'customization-backups')))
  const sibling = join(home, name === 'antigravity' ? 'plugins/local/plugin.json' : 'skills/local/SKILL.md')
  mkdirSync(dirname(sibling), {recursive: true})
  writeFileSync(sibling, name === 'antigravity' ? '{"name":"local"}' : '# local')
  unrelated.set(sibling, hash(sibling))

  const changed = [instructions]
  if (name === 'codex') changed.push('skills/managed-jobs/scripts/ManagedJob.SessionStartHook.ps1')
  if (name === 'claude') changed.push('hooks/managed-jobs/ManagedJob.StopHook.ps1')
  for (const path of changed) {
    const file = join(home, path)
    const current = hash(file)
    writeFileSync(file, '# previous ' + path + '\r\n')
    prior.set(file, {home, path, current, previous: hash(file)})
  }
  if (name === 'codex' || name === 'claude') {
    const path = name === 'codex' ? 'hooks.json' : 'settings.json'
    const file = join(home, path)
    const settings = JSON.parse(readFileSync(file))
    settings.hooks.UserPromptSubmit = [{hooks: [{type: 'command', command: 'local-handler'}]}]
    if (name === 'claude') settings.env = {LOCAL_THEME: 'blue'}
    const old = structuredClone(settings)
    old.hooks.PreToolUse[0].hooks[0].timeout = 1
    writeFileSync(file, JSON.stringify(old) + '\r\n')
    prior.set(file, {home, path, settings, previous: hash(file)})
  }
}
install()
const originals = new Map()
for (const [home, before] of backups) {
  const dir = join(home, 'customization-backups')
  const added = readdirSync(dir).filter(name => !before.includes(name))
  assert.equal(added.length, 1, 'one upgrade backup for ' + home)
  originals.set(home, join(dir, added[0]))
}
for (const [file, entry] of prior) {
  checkUpgrade(file, entry)
  const {home, path, previous} = entry
  assert.equal(hash(join(originals.get(home), path)), previous, 'backup ' + path)
}
for (const [file, digest] of unrelated) assert.equal(hash(file), digest, 'preserve ' + file)

const before = snapshot()
install()
assert.deepEqual(snapshot(), before, 'in-sync reinstall changed files or created backups')

// Rehearse restoring the edited paths, then run the same upgrade again.
for (const [file, {home, path, previous}] of prior) {
  copyFileSync(join(originals.get(home), path), file)
  assert.equal(hash(file), previous, 'restore ' + path)
}
install()
for (const [file, entry] of prior) checkUpgrade(file, entry)
for (const [file, digest] of unrelated) assert.equal(hash(file), digest, 'preserve ' + file)
console.log('Installation migration baseline: OK')
