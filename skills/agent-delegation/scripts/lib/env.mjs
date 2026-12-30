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
const t3SecretName = /^T3_ACP_MCP_AUTHORIZATION$|^(T3_|T3CODE_).*(AUTH|TOKEN|SECRET|KEY|PASSWORD|COOKIE|CREDENTIAL|_CALL$)/i
const trivialLiteral = /^(true|false|null|\d+)$/i

export function createRedactor(env = process.env) {
  const secrets = []
  for (const [key, raw] of Object.entries(env ?? {})) {
    if (typeof raw !== 'string' || !raw) continue
    const isAuth = /^T3_ACP_MCP_AUTHORIZATION$/i.test(key)
    if (!isAuth && (!t3SecretName.test(key) || raw.length < 6 || trivialLiteral.test(raw.trim()))) continue
    secrets.push(raw)
    const escaped = JSON.stringify(raw).slice(1, -1)
    if (escaped !== raw) secrets.push(escaped)
  }
  const unique = [...new Set(secrets)].sort((a, b) => b.length - a.length)
  if (!unique.length) return text => text
  return text => {
    let clean = String(text)
    for (const secret of unique) clean = clean.replaceAll(secret, '[REDACTED]')
    return clean
  }
}

function redactJsonValue(value, redact) {
  if (typeof value === 'string') return redact(value)
  if (Array.isArray(value)) return value.map(item => redactJsonValue(item, redact))
  if (value && typeof value === 'object') {
    const out = {}
    for (const [k, v] of Object.entries(value)) out[k] = redactJsonValue(v, redact)
    return out
  }
  return value
}

export function redactJsonLine(line, redact) {
  const trimmed = String(line).trimStart()
  if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
    try { return JSON.stringify(redactJsonValue(JSON.parse(line), redact)) } catch { /* fall through */ }
  }
  return redact(line)
}

export function childEnv(transport, {env = process.env, access, cwd = process.cwd(), clientName = 'agent-delegation'} = {}) {
  // A delegate may work with T3 Code itself, so it inherits that environment,
  // but must never inherit Git repo-selection overrides pointing at another checkout.
  let result = without(env, gitRepoOverrides)
  if (access === 'diff-only') {
    // Untrusted input gets no token that acts as the calling thread, and no
    // inherited GIT_DIR or parent directory that leads to a checkout.
    result = {...without(withoutGit(result), /^T3_ACP_MCP_AUTHORIZATION$/i), GIT_CEILING_DIRECTORIES: dirname(resolve(cwd))}
  }
  // These approve tools that the command line does not.
  if (transport === 'copilot') result = without(result, /^COPILOT_(ALLOW_ALL|ASSISTED_APPROVAL)$/i)
  // Claude Desktop hides transcripts marked with the `claude -p` default, sdk-cli.
  if (transport === 'claude') result = {...without(result, /^CLAUDE_CODE_ENTRYPOINT$/i), CLAUDE_CODE_ENTRYPOINT: clientName}
  return result
}
