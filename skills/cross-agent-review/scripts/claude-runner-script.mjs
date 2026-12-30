import {existsSync, realpathSync, statSync} from 'node:fs'
import {homedir} from 'node:os'
import {dirname, join, resolve} from 'node:path'
import {fileURLToPath} from 'node:url'

const self = fileURLToPath(import.meta.url)

// Both the panel probe and the PowerShell launcher prefer their installed
// sibling, then explicit homes, then the remaining default installations.
export function claudeRunnerScript(env = process.env, home = homedir(), skillDir = dirname(dirname(self))) {
  const agy = env.ANTIGRAVITY_CONFIG_DIR || join(home, '.gemini', 'config')
  const plugin = join(agy, 'plugins', 'agent-customizations')
  const homes = [
    env.CODEX_HOME, env.COPILOT_HOME, ...(env.ANTIGRAVITY_CONFIG_DIR ? [plugin, agy] : []),
    env.CODEX_HOME || join(home, '.codex'), env.COPILOT_HOME || join(home, '.copilot'), plugin,
  ].filter(Boolean)
  const root = resolve(dirname(skillDir)).toLowerCase()
  const sibling = [...homes, agy].find(dir => resolve(dir, 'skills').toLowerCase() === root)
  return [sibling, ...homes].filter(Boolean)
    .map(dir => resolve(dir, 'skills', 'claude-runner', 'scripts', 'Invoke-ClaudeRunner.ps1'))
    .find(path => statSync(path, {throwIfNoEntry:false})?.isFile())
}

if (existsSync(process.argv[1] ?? '') && realpathSync.native(process.argv[1]) === realpathSync.native(self)) {
  const runner = claudeRunnerScript()
  if (runner) console.log(runner)
  else process.exitCode = 1
}
