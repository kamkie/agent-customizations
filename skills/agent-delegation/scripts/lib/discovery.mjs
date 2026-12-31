// Find client programs and installed skill scripts. The code under review must not
// supply them: Windows looks up bare names in the current directory first, npm puts
// a checkout's node_modules/.bin on PATH, and links can lead back into a checkout.
// So judge every candidate by its real location.
import {accessSync, constants, existsSync, readFileSync, realpathSync, statSync} from 'node:fs'
import {homedir} from 'node:os'
import {basename, delimiter, dirname, isAbsolute, join, relative, resolve, sep} from 'node:path'
import {fileURLToPath} from 'node:url'
import {envValue} from './env.mjs'

const windows = process.platform === 'win32'
const ownSkillDir = dirname(dirname(dirname(fileURLToPath(import.meta.url))))

export function canonical(path) {
  const full = resolve(path)
  try { return realpathSync.native(full) } catch { return full }
}

// False when the path cannot be resolved: an unverifiable location is not outside.
export function isOutsideCheckout(path, checkoutRoot) {
  let real
  try { real = realpathSync.native(path) } catch { return false }
  return [checkoutRoot].flat().every(root => {
    const step = relative(canonical(root), real)
    return isAbsolute(step) || step.split(sep)[0] === '..'
  })
}

export function checkoutRoot(dir) {
  for (let current = canonical(dir); ; current = dirname(current)) {
    if (existsSync(join(current, '.git'))) return current
    if (dirname(current) === current) return null
  }
}

export function checkoutRoots(cwd, env = process.env) {
  const workTree = envValue(env, 'GIT_WORK_TREE')
  const roots = [checkoutRoot(cwd), checkoutRoot(process.cwd()), workTree && canonical(resolve(cwd, workTree))]
  return [...new Set(roots.filter(Boolean))]
}

function isProgram(file) {
  try {
    if (!statSync(file).isFile()) return false
    if (!windows) accessSync(file, constants.X_OK)
    return true
  } catch { return false }
}

export function findOnPath(names, {checkouts = [], env = process.env, usable = () => true} = {}) {
  const entries = (envValue(env, 'PATH') ?? '').split(delimiter)
    .map(entry => entry.trim().replace(/^"(.*)"$/, '$1')).filter(entry => isAbsolute(entry))
  for (const name of [names].flat()) {
    const found = entries.map(entry => join(entry, name))
      .find(file => isProgram(file) && isOutsideCheckout(file, checkouts) && usable(file))
    if (found) return found
  }
  return null
}

export function findGit(options) {
  const git = findOnPath(windows ? 'git.exe' : 'git', options)
  if (!git) throw Error('Cannot find git on PATH outside the reviewed checkout')
  return git
}

// Package managers install Windows commands as batch shims. Start their target
// directly: a cmd.exe wrapper re-parses arguments and can orphan its child.
function shimTarget(file) {
  const targets = [...readFileSync(file, 'utf8').matchAll(/%(?:~dp0|dp0%)\\?([^"%\r\n]+?\.(?:exe|[cm]?js))"/gi)]
    .map(match => join(dirname(file), match[1])).filter(target => basename(target).toLowerCase() !== 'node.exe')
  return targets.findLast(target => existsSync(target))
}

function describe(file, options) {
  const outside = path => {
    if (!isOutsideCheckout(path, options.checkouts ?? []))
      throw Error('Refusing to start a client from inside the reviewed checkout: ' + path)
    return path
  }
  outside(file)
  if (/\.[cm]?js$/i.test(file)) return {binary: file, command: process.execPath, prefix: [file]}
  if (/\.ps1$/i.test(file)) {
    const shell = findOnPath(windows ? ['pwsh.exe', 'powershell.exe'] : 'pwsh', options)
    if (!shell) throw Error('Cannot find PowerShell to start ' + file)
    return {binary: file, command: shell, prefix: ['-NoProfile', '-NonInteractive', '-File', file]}
  }
  if (windows && /\.(cmd|bat)$/i.test(file)) {
    const target = shimTarget(file)
    if (!target) return {binary: file, command: file, prefix: [], batch: true}
    return {...describe(target, options), binary: file}
  }
  return {binary: file, command: file, prefix: []}
}

// Returns {binary, command, prefix, batch?} or throws when nothing safe is installed.
export function resolveCli(transport, options = {}) {
  const variable = `AGENT_DELEGATION_${transport.toUpperCase()}_BIN`
  const override = envValue(options.env ?? process.env, variable)?.trim()
  if (override) {
    if (!isAbsolute(override) || !existsSync(override)) throw Error(`${variable} is not an existing absolute path: ${override}`)
    return describe(override, options)
  }
  const shims = [`${transport}.cmd`, `${transport}.bat`]
  // Codex Desktop can add its own codex.exe, so prefer the npm installation.
  const names = !windows ? [transport] : transport === 'codex' ? [...shims, 'codex.exe'] : [`${transport}.exe`, ...shims]
  const usable = file => { try { return Boolean(describe(file, options)) } catch { return false } }
  const found = findOnPath(names, {...options, usable})
  if (!found) throw Error(`Cannot find ${transport} on PATH outside the reviewed checkout. Install its CLI or set ${variable}.`)
  return describe(found, options)
}

// Find a script of an installed skill, preferring the agent home this copy runs from.
export function resolveSkillScript(skill, script, {checkout, env = process.env, home = homedir(), skillDir = ownSkillDir} = {}) {
  const agyDir = envValue(env, 'ANTIGRAVITY_CONFIG_DIR') || join(home, '.gemini', 'config')
  const homes = [envValue(env, 'CLAUDE_CONFIG_DIR') || join(home, '.claude'), envValue(env, 'CODEX_HOME') || join(home, '.codex'),
    envValue(env, 'COPILOT_HOME') || join(home, '.copilot'), join(agyDir, 'plugins', 'agent-customizations'), agyDir]
  const comparable = path => windows ? resolve(path).toLowerCase() : resolve(path)
  const own = homes.filter(path => comparable(join(path, 'skills')) === comparable(dirname(skillDir)))
  const checkouts = checkout ? [checkout] : checkoutRoots(process.cwd(), env)
  const found = [...own, ...homes].map(path => join(path, 'skills', skill, 'scripts', script))
    .find(path => existsSync(path) && isOutsideCheckout(path, checkouts))
  if (!found) throw Error(`Install the ${skill} skill outside the reviewed checkout first`)
  return found
}

export const resolveAgentDelegationScript = options => resolveSkillScript('agent-delegation', 'delegate.mjs', options)
