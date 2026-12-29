// Find the installed codex-app-review script. Run directly, it takes the
// checkout root and prints the path.
import {existsSync, realpathSync} from 'node:fs'
import {homedir} from 'node:os'
import {dirname, isAbsolute, join, relative, sep} from 'node:path'
import {fileURLToPath} from 'node:url'

const self = fileURLToPath(import.meta.url)

// Prefer a sibling installed in the same agent home. The code under review must
// not supply its reviewer, so judge each candidate by its real location: an
// agent home, or a link in one, can lead into the checkout.
export function codexReviewScript(checkout, env = process.env, home = homedir(), skillDir = dirname(dirname(self))) {
  const agyDir = env.ANTIGRAVITY_CONFIG_DIR || join(home, '.gemini', 'config')
  const homes = [env.CLAUDE_CONFIG_DIR || join(home, '.claude'), env.COPILOT_HOME || join(home, '.copilot'),
    join(agyDir, 'plugins', 'agent-customizations'), agyDir]
  const normalized = path => path.replace(/[\\/]+$/, '').toLowerCase()
  const sibling = homes.filter(path => normalized(join(path, 'skills')) === normalized(dirname(skillDir)))
  const root = realpathSync.native(checkout)
  const outside = path => {
    const step = relative(root, realpathSync.native(path))
    return isAbsolute(step) || step.split(sep)[0] === '..'
  }
  const script = [...sibling, ...homes]
    .map(path => join(path, 'skills', 'codex-app-review', 'scripts', 'codex-app-review.mjs'))
    .find(path => existsSync(path) && outside(path))
  if (!script) throw Error('Install the codex-app-review skill outside the reviewed checkout before reviewing with Codex')
  return script
}

if (existsSync(process.argv[1] ?? '') && realpathSync.native(process.argv[1]) === realpathSync.native(self)) {
  try {
    console.log(codexReviewScript(process.argv[2]))
  } catch (error) {
    console.error(error.message)
    process.exitCode = 1
  }
}
