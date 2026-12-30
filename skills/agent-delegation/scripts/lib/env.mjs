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

// A diagnostic can contain JSON inside a JSONL string. Decode up to both layers
// for matching, but splice the original so unrelated escapes and formatting survive.
function maskTokens(source, secrets) {
  const spans = [], insideEscape = new Set()
  let text = source, offsets
  for (let depth = 0; depth <= 2; depth++) {
    for (const secret of secrets) {
      for (let i = text.indexOf(secret); i !== -1; i = text.indexOf(secret, i + secret.length)) {
        const end = i + secret.length
        spans.push([offsets?.[i] ?? i, offsets?.[end] ?? end])
      }
    }
    if (depth === 2 || !text.includes('\\')) break
    const starts = new Uint32Array(text.length + 1)
    let cursor = 0, count = 0, sawQuote = false
    const copyUntil = end => {
      for (; cursor <= end; cursor++) starts[count++] = offsets?.[cursor] ?? cursor
    }
    const decoded = text.replace(/["\r\n\0]|\\(?:["\\/bfnrt]|u[\da-fA-F]{4})/g, (part, i) => {
      if (part.length === 1) {
        // A stray quote in prose must not disable later escapes.
        sawQuote = part === '"'
        return '\0'
      }
      copyUntil(i)
      // Outside JSON a literal backslash can precede a raw token.
      for (; cursor < i + part.length; cursor++) if (sawQuote) insideEscape.add(offsets?.[cursor] ?? cursor)
      return JSON.parse('"' + part + '"')
    })
    if (decoded.length === text.length) break
    copyUntil(text.length)
    text = decoded
    offsets = starts
  }
  let result = '', cursor = 0
  for (const [start, end] of spans.sort(([a], [b]) => a - b)) {
    if (insideEscape.has(start) || insideEscape.has(end)) continue
    if (start >= cursor) result += source.slice(cursor, start) + '[REDACTED]'
    cursor = Math.max(cursor, end)
  }
  return result + source.slice(cursor)
}

// Return a function that masks these credentials wherever they appear: as written,
// JSON-escaped or percent-encoded. It matches exact values and guesses nothing else.
export function createRedactor(env = process.env) {
  const secrets = new Set()
  const add = value => {
    if (value.length < minSecretLength) return
    secrets.add(value)
    secrets.add(encodeURIComponent(value.toWellFormed()))
  }
  for (const [name, value] of Object.entries(env)) {
    if (typeof value !== 'string') continue
    // Keep the scheme readable and mask the bare token, which can also appear alone.
    if (secretName.test(name)) add(value.trim().replace(/^(?:Bearer|Basic)\s+/i, ''))
    else if (headersName.test(name)) for (const match of value.matchAll(/\b(?:Bearer|Basic)(?:\s|%20)+([^\s"',;]+)/gi)) add(match[1])
  }
  return secrets.size ? text => maskTokens(String(text), secrets) : String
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
