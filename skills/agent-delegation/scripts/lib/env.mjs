import {dirname, resolve} from 'node:path'

// Windows treats variable names as case-insensitive, but a copied environment does not.
export function envValue(env, name) {
  if (env[name] !== undefined || process.platform !== 'win32') return env[name]
  const key = Object.keys(env).find(key => key.toUpperCase() === name.toUpperCase())
  return key && env[key]
}

const without = (env, pattern) => Object.fromEntries(Object.entries(env).filter(([key]) => !pattern.test(key)))

export const withoutGit = env => without(env, /^GIT_/i)

// Repository-selection and Git-config overrides from a parent checkout can
// silently redirect Git operations or push URLs inside a delegated worktree.
const gitRepoOverrides = /^GIT_(DIR|WORK_TREE|INDEX_FILE|COMMON_DIR|OBJECT_DIRECTORY|ALTERNATE_OBJECT_DIRECTORIES|SUPER_PREFIX|CONFIG($|_))/i
// Credentials that T3 Code hands to agents, such as T3_ACP_MCP_AUTHORIZATION and
// T3_MCP_BEARER_TOKEN, and other T3 variables whose name ends like a credential.
const secretName = /^T3(?:CODE)?_(?:\w+_)?(?:AUTHORIZATION|TOKEN|SECRET|PASSWORD|API_KEY)$/i
const headersName = /^T3(?:CODE)?_(?:\w+_)?HEADERS$/i
// A shorter value could be an ordinary word or number in the output.
const minSecretLength = 8

// Return a function that masks these credentials wherever they appear: as written,
// JSON-escaped or percent-encoded. It matches exact values and guesses nothing else.
export function createRedactor(env = process.env) {
  const secrets = new Set()
  const add = value => {
    if (value.length < minSecretLength) return
    // A JSONL log can hold JSON inside a JSON string.
    const escaped = JSON.stringify(value).slice(1, -1), nested = JSON.stringify(escaped).slice(1, -1)
    for (const form of [value, escaped, nested, encodeURIComponent(value.toWellFormed())]) secrets.add(form)
  }
  for (const [name, value] of Object.entries(env)) {
    if (typeof value !== 'string') continue
    // Keep the scheme readable and mask the bare token, which can also appear alone.
    if (secretName.test(name)) add(value.trim().replace(/^(?:Bearer|Basic)\s+/i, ''))
    else if (headersName.test(name)) for (const match of value.matchAll(/\b(?:Bearer|Basic)(?:\s|%20)+([^\s"',;]+)/gi)) add(match[1])
  }
  // Longest first, so one credential inside another leaves no remainder.
  const ordered = [...secrets].sort((a, b) => b.length - a.length)
  return text => ordered.reduce((clean, secret) => clean.replaceAll(secret, '[REDACTED]'), String(text))
}

export function childEnv(transport, {env = process.env, access, cwd = process.cwd(), clientName = 'agent-delegation'} = {}) {
  // A delegate may work with T3 Code itself, so it inherits that environment,
  // but must never inherit Git repo-selection overrides pointing at another checkout.
  let result = without(env, gitRepoOverrides)
  if (access === 'diff-only') {
    // Untrusted input gets no token that acts as the calling thread, and no
    // inherited GIT_DIR or parent directory that leads to a checkout.
    result = {...without(withoutGit(result), /^T3_(?:ACP_MCP_AUTHORIZATION|MCP_BEARER_TOKEN)$/i), GIT_CEILING_DIRECTORIES: dirname(resolve(cwd))}
  }
  // These approve tools that the command line does not.
  if (transport === 'copilot') result = without(result, /^COPILOT_(ALLOW_ALL|ASSISTED_APPROVAL)$/i)
  // Claude Desktop hides transcripts marked with the `claude -p` default, sdk-cli.
  if (transport === 'claude') result = {...without(result, /^CLAUDE_CODE_ENTRYPOINT$/i), CLAUDE_CODE_ENTRYPOINT: clientName}
  return result
}
