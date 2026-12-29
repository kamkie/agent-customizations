#!/usr/bin/env node
import {spawnSync} from 'node:child_process'
import {createHash} from 'node:crypto'
import {lstatSync, readFileSync, realpathSync} from 'node:fs'
import {dirname, join, resolve} from 'node:path'
import {isDeepStrictEqual, parseArgs} from 'node:util'

const catalog = readFileSync(new URL('../config/manifest.json', import.meta.url))
const {targets} = JSON.parse(catalog)
const digest = value => createHash('sha256').update(value).digest('hex')
const fingerprint = /^[a-f0-9]{64}$/

function check(condition, message) {
  if (!condition) throw new Error(message)
}

function directory(path) {
  check(lstatSync(path).isDirectory(), 'Expected a directory: ' + path)
  return path
}

// Consult only the root and paths named by the receipt and reviewed mappings.
// A link or wrong-shaped parent makes that entry unsafe to follow.
function locate(root, name) {
  const segments = name.split('/')
  let path = root
  for (const [i, segment] of segments.entries()) {
    check(segment && segment !== '.' && segment !== '..' && !/[\\:\0]/.test(segment),
      'Invalid receipt path: ' + name)
    path = join(path, segment)
    const stat = lstatSync(path, {throwIfNoEntry: false})
    if (!stat) return null
    if (stat.isSymbolicLink() || (i < segments.length - 1 && !stat.isDirectory())) {
      return {state: 'blocked', parent: segments.slice(0, i + 1).join('/')}
    }
    if (i === segments.length - 1) return {state: stat.isFile() ? 'file' : 'other', path}
  }
}

function receipt(file, name, pin) {
  const path = resolve(file)
  check(lstatSync(path).isFile(), 'Expected a profile receipt')
  const bytes = readFileSync(path)
  const hash = digest(bytes)
  check(pin === undefined || hash === pin, 'The reviewed receipt changed')
  const data = JSON.parse(bytes)
  const selection = data.targets?.[name]
  check(data.schema === 1 && typeof data.profile === 'string' && selection && Object.hasOwn(data.targets, name) &&
    ['skills', 'plugins', 'hooks'].every(key => Array.isArray(selection[key])) &&
    selection.files && typeof selection.files === 'object' && !Array.isArray(selection.files),
  'Unsupported receipt or unavailable target: ' + name)
  const folder = selection.directory ?? name
  const native = name === 'antigravity' && folder === name + '/.gemini/config'
  check(folder === name || native, 'Unexpected directory for ' + name)
  const root = directory(dirname(path))
  let home = root
  for (const part of folder.split('/')) home = directory(join(home, part))
  return {hash, home, native, data, selection}
}

function difference(before, after) {
  const added = Object.keys(after).filter(k => !Object.hasOwn(before, k))
  const omitted = Object.keys(before).filter(k => !Object.hasOwn(after, k))
  const changed = Object.keys(after).filter(k => Object.hasOwn(before, k) && before[k] !== after[k])
  return {added, omitted, changed}
}

const normalize = path => process.platform === 'win32' ? path.replaceAll('\\', '/').toLowerCase() : path

function commandRoot(path) {
  const local = process.platform === 'win32' ? /^[a-z]:\//.test(path) : path.startsWith('/')
  if (!local) return path
  try { return normalize(realpathSync.native(path)) }
  catch { return path }
}

// Normalize only recognized -File operands. A legacy installation has its
// own root. A moved export must still expose commands aimed at the old one.
function bindings(value, entries, home, relocate) {
  const prefix = normalize(home)
  const canonical = normalize(realpathSync.native(home))
  return JSON.parse(JSON.stringify(value ?? null), (key, text) => {
    if (!['command', 'commandWindows'].includes(key) || typeof text !== 'string') return text
    return text.replace(/-File "([^"]+)"/, (full, path) => {
      const actual = normalize(path)
      const entry = entries.find(item => actual.endsWith('/' + normalize(item.script)))
      if (!entry) return full
      const suffix = '/' + normalize(entry.script)
      const root = actual.slice(0, -suffix.length)
      return '-File "' + (relocate || root === prefix ? canonical : commandRoot(root)) + suffix + '"'
    })
  })
}

function audit(selected, previous, name, legacy) {
  const {data, selection, hash} = selected
  const home = legacy ? directory(resolve(legacy)) : selected.home
  const config = selection.mapping ?? targets[name]
  const files = selection.files
  const delta = previous ? difference(previous.selection.files, files) : undefined
  const changed = []
  const blocked = new Set()
  const localSettings = []
  const omitted = new Set(delta?.omitted)
  const retired = new Set()
  const skillRoot = config.skillsDestination ?? 'skills'
  let context
  if (data.profile.toLowerCase() === 'contextual') {
    check(fingerprint.test(data.contextHash) && selection.context && data.contextAdapters && selection.adapters,
      'Incomplete contextual receipt')
    let catalogMatches = null
    try {
      catalogMatches = digest(readFileSync(new URL('./profile-catalog.json', import.meta.url))) === data.contextHash
    } catch (error) {
      if (error.code !== 'ENOENT') throw error
    }
    for (const [key, file] of Object.entries(data.contextAdapters)) {
      if (!config.skills.includes(key) || selection.skills.includes(key)) continue
      check(selection.adapters?.[key] === file && Object.hasOwn(files, skillRoot + '/' + key + '/' + file),
        'Missing executable adapter: ' + key)
    }
    context = {
      name: selection.context, catalogMatches, extra: selection.includeSkill, skills: selection.skills,
      adapters: selection.adapters, unavailable: selection.unavailable,
      campaign: selection.campaign, summaryBytes: selection.summaryBytes,
    }
  }
  for (const key of selection.skills) {
    check(Object.hasOwn(files, skillRoot + '/' + key + '/SKILL.md'), 'Missing skill entry: ' + key)
  }
  for (const skill of config.skills) {
    if (!selection.skills.includes(skill)) omitted.add(skillRoot + '/' + skill + '/SKILL.md')
  }
  for (const plugin of config.plugins?.entries ?? []) {
    const path = config.plugins.destination + '/' + plugin + '/.claude-plugin/plugin.json'
    if (selection.plugins.includes(plugin)) check(Object.hasOwn(files, path), 'Missing plugin entry: ' + plugin)
    else omitted.add(path)
  }
  for (const skill of config.retiredSkills ?? []) retired.add(skillRoot + '/' + skill)
  for (const entry of config.retiredHooks?.entries ?? []) retired.add(entry.script)
  if (config.pluginBundle) omitted.add(config.pluginBundle.root + '/plugin.json')
  omitted.add(config.instructions.destination)
  if (selection.instructions) {
    check(selection.instructions === config.instructions.destination &&
      Object.hasOwn(files, selection.instructions), 'Missing instruction entry')
  }

  for (const [file, expected] of Object.entries(files)) {
    check(typeof expected === 'string' && fingerprint.test(expected), 'Invalid hash for ' + file)
    const actual = locate(home, file)
    if (!actual) changed.push({file, state: 'missing'})
    else if (actual.state === 'blocked') blocked.add(actual.parent)
    else if (actual.state !== 'file') changed.push({file, state: actual.state})
    else if (digest(readFileSync(actual.path)) !== expected) changed.push({file, state: 'modified'})
  }

  const active = config.hooks?.entries ?? []
  for (const id of selection.hooks) {
    const entry = active.find(hook => hook.id === id)
    check(entry && Object.hasOwn(files, entry.script) && Object.hasOwn(files, config.hooks.destination),
      'Incomplete hook mapping: ' + id)
  }
  for (const entry of active) {
    if (!selection.hooks.includes(entry.id)) omitted.add(entry.script)
  }
  for (const file of new Set([...omitted, ...retired])) {
    if (Object.hasOwn(files, file)) continue
    const observed = locate(home, file)
    if (observed?.state === 'blocked') blocked.add(observed.parent)
    else if (observed) changed.push({file, state: retired.has(file) ? 'retired' : 'deselected'})
  }

  // Inspect registered commands as well as file hashes. An unchanged copy
  // moved elsewhere can still point back to the old home.
  const hooks = []
  const settings = new Set([config.hooks?.destination, config.retiredHooks?.destination].filter(Boolean))
  for (const file of settings) {
    const found = locate(home, file)
    if (!found) continue
    if (found.state === 'blocked') {
      blocked.add(found.parent)
      continue
    }
    if (found.state !== 'file') {
      changed.push({file, state: 'unreadable-settings'})
      continue
    }
    let parsed
    try {
      parsed = JSON.parse(readFileSync(found.path, 'utf8').replace(/^\uFEFF/, ''))
      check(parsed && typeof parsed === 'object' && !Array.isArray(parsed), 'Settings object')
    } catch {
      changed.push({file, state: 'unreadable-settings'})
      continue
    }
    const commands = []
    const bundle = config.pluginBundle?.root
    const pluginHooks = file === config.retiredHooks?.destination && config.retiredHooks.handlerFormat === 'antigravity'
    const current = bindings(pluginHooks ? parsed : parsed.hooks, active, home, false)
    if (file === config.hooks?.destination && selection.bindings &&
        isDeepStrictEqual(current, bindings(selection.bindings, active, home, Boolean(legacy)))) {
      const index = changed.findIndex(item => item.file === file && item.state === 'modified')
      if (index >= 0) {
        changed.splice(index, 1)
        const {hooks: generated, ...preferences} = parsed
        if (!isDeepStrictEqual(preferences, selection.settings ?? {})) localSettings.push(file)
      }
    }
    function collect(value) {
      if (!value || typeof value !== 'object') return
      for (const [key, child] of Object.entries(value)) {
        if (['command', 'commandWindows'].includes(key) && typeof child === 'string') {
          commands.push(child)
        } else collect(child)
      }
    }
    collect(current)
    for (const entry of [...active, ...(config.retiredHooks?.entries ?? [])]) {
      const expected = selection.hooks.includes(entry.id)
      const tagged = commands.filter(command => command.includes('-ManagedHookId "' + entry.id + '"'))
      const relative = bundle && entry.script.startsWith(bundle + '/') ? entry.script.slice(bundle.length + 1) : entry.script
      const script = commands.some(command => !command.includes('-ManagedHookId') &&
        normalize(command).includes('/' + normalize(relative) + '"'))
      if (!expected && (tagged.length || script)) {
        hooks.push({id: entry.id, state: active.includes(entry) ? 'deselected-active' : 'retired-active'})
      } else if (expected && file === config.hooks.destination) {
        const path = '"' + normalize(join(realpathSync.native(home), entry.script)) + '"'
        if (!tagged.length || tagged.some(command => !command.includes(path))) {
          hooks.push({id: entry.id, state: 'wrong-binding'})
        }
      }
    }
  }
  for (const file of blocked) changed.push({file, state: 'blocked'})
  const clean = !changed.length && !hooks.length
  return {
    profile: data.profile, target: name, home, receiptHash: hash, sourceCommit: data.sourceCommit ?? null,
    context,
    catalogMatches: data.manifestHash ? data.manifestHash === digest(catalog) : null,
    ownership: legacy ? 'unknown' : 'export', clean, changed, hooks, localSettings, delta,
  }
}

function environment(selected, name) {
  const {home, native} = selected
  const mapping = selected.selection.mapping ?? targets[name]
  const overrides = {[mapping.homeEnvironmentVariable]: home}
  if (name === 'copilot') overrides.COPILOT_CACHE_HOME = join(home, 'cache')
  if (name === 'antigravity') {
    check(native, 'Export with -NativeLayout for Antigravity discovery')
    overrides.USERPROFILE = overrides.HOME = dirname(dirname(home))
    overrides.XDG_CONFIG_HOME = join(overrides.HOME, '.config')
  }
  return overrides
}

function main() {
  const args = process.argv.slice(2)
  const split = args.indexOf('--')
  const tail = split < 0 ? [] : args.splice(split).slice(1)
  const string = {type: 'string'}
  const {values, positionals} = parseArgs({args, allowPositionals: true, options: {
    receipt: string, previous: string, target: string, expect: string, 'legacy-home': string,
  }})
  const [action] = positionals
  const name = values.target
  check(positionals.length === 1 && ['inspect', 'run'].includes(action) &&
    values.receipt && name, 'Use inspect or run with --receipt <file> --target <client>')
  const selected = receipt(values.receipt, name, values.expect)
  const previous = values.previous && receipt(values.previous, name)
  const result = audit(selected, previous, name, values['legacy-home'])
  if (action === 'inspect') {
    check(split < 0, 'Use run for a command')
    console.log(JSON.stringify(result, null, 2))
    if (!result.clean) process.exitCode = 1
    return
  }
  check(!values['legacy-home'] && tail.length, 'Run takes an export and -- followed by a command')
  check(result.clean, 'Inspect profile drift before starting a session')
  const child = spawnSync(tail[0], tail.slice(1), {
    stdio: 'inherit', env: {...process.env, ...environment(selected, name)},
  })
  if (child.error) throw child.error
  process.exitCode = child.status ?? 1
}

try {
  main()
} catch (error) {
  console.error(error.message)
  process.exitCode = 2
}
