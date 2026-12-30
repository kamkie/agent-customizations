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
const secretWord = /(?:auth|token|secret|key|password|passphrase|cookie|credential|bearer|jwt|pin)/i
const configSuffix = /(?:_enabled|_disabled|_mode|_count|_limit|_max|_min|_timeout|_port|_level|_debug|_verbose|_format)$/i
const t3ExplicitSecret = name => /^T3_ACP_MCP_AUTHORIZATION$/i.test(name) ||
  (/^(T3_|T3CODE_)/i.test(name) && secretWord.test(name) && !configSuffix.test(name) && !/^T3CODE_MAX_TOKENS$/i.test(name))
const t3ContextualSecret = /^(T3_|T3CODE_).*(URL|HEADER|_CALL$)/i
const trivialBoolNull = /^(true|false|null)$/i
const trivialLiteral = /^(true|false|null|\d+)$/i

function canonicalJson(value) {
  if (Array.isArray(value)) return '[' + value.map(canonicalJson).join(',') + ']'
  if (value && typeof value === 'object')
    return '{' + Object.keys(value).sort().map(k => JSON.stringify(k) + ':' + canonicalJson(value[k])).join(',') + '}'
  return JSON.stringify(value)
}

export function createRedactor(env = process.env) {
  const secrets = []
  const exactJson = new Set()
  const explicitNumbers = new Set()
  const addTextSecret = (value, {allowShort = false} = {}) => {
    if (typeof value !== 'string') return
    const trimmed = value.trim()
    if (!trimmed || trivialBoolNull.test(trimmed)) return
    if (!allowShort && trimmed.length < 4) return
    secrets.push(value)
    const escaped = JSON.stringify(value).slice(1, -1)
    if (escaped !== value) secrets.push(escaped)
    if (/^-?\d+(?:\.\d+)?$/.test(trimmed) && (allowShort || trimmed.length >= 4)) {
      const num = Number(trimmed)
      if (Number.isFinite(num)) explicitNumbers.add(num)
    }
  }
  const collectJsonLeaves = node => {
    if (Array.isArray(node)) { for (const item of node) collectJsonLeaves(item); return }
    if (!node || typeof node !== 'object') return
    for (const [k, v] of Object.entries(node)) {
      if (secretWord.test(k) && !configSuffix.test(k)) {
        if (typeof v === 'string') addTextSecret(v)
        else if (typeof v === 'number' && Number.isFinite(v) && String(v).length >= 4) {
          addTextSecret(String(v))
          explicitNumbers.add(v)
        }
      }
      if (v && typeof v === 'object') collectJsonLeaves(v)
    }
  }
  for (const [key, raw] of Object.entries(env ?? {})) {
    if (typeof raw !== 'string' || !raw) continue
    const isAuth = /^T3_ACP_MCP_AUTHORIZATION$/i.test(key)
    const explicit = t3ExplicitSecret(key)
    const contextual = !explicit && t3ContextualSecret.test(key) && raw.length >= 6 && !trivialLiteral.test(raw.trim())
    if (!explicit && !contextual) continue
    addTextSecret(raw, {allowShort: isAuth})
    // Extract Bearer / Basic tokens and credential-named HTTP headers.
    for (const match of raw.matchAll(/\b(?:Bearer|Basic)\s+([^\s"',;]+)/gi)) addTextSecret(match[1], {allowShort: isAuth})
    for (const line of raw.split(/\r?\n/)) {
      const header = /^\s*([A-Za-z0-9-]+)\s*:\s*(.+?)\s*$/.exec(line)
      if (header && secretWord.test(header[1]) && !configSuffix.test(header[1])) addTextSecret(header[2])
    }
    // Parse URL userinfo and credential-named query parameters (encoded and decoded).
    for (const urlMatch of raw.matchAll(/\b[a-z][a-z0-9+.-]*:\/\/[^\s"'<>]+/gi)) {
      try {
        const parsedUrl = new URL(urlMatch[0])
        if (parsedUrl.password) {
          addTextSecret(parsedUrl.password)
          try { addTextSecret(decodeURIComponent(parsedUrl.password)) } catch { /* ignore invalid pct */ }
        }
        for (const [paramKey, paramVal] of parsedUrl.searchParams.entries()) {
          if (secretWord.test(paramKey) && !configSuffix.test(paramKey)) {
            addTextSecret(paramVal)
            addTextSecret(encodeURIComponent(paramVal))
          }
        }
        // Also capture the exact raw query-string token encoding as written in the URL.
        for (const rawParam of parsedUrl.search.replace(/^\?/, '').split('&')) {
          const eq = rawParam.indexOf('=')
          if (eq <= 0) continue
          const k = rawParam.slice(0, eq), v = rawParam.slice(eq + 1)
          if (secretWord.test(k) && !configSuffix.test(k)) addTextSecret(v)
        }
      } catch { /* not a valid URL */ }
    }
    const trimmed = raw.trim()
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        const parsed = JSON.parse(trimmed)
        if (parsed && typeof parsed === 'object') {
          exactJson.add(canonicalJson(parsed))
          collectJsonLeaves(parsed)
        }
      } catch { /* not JSON */ }
    }
  }
  const unique = [...new Set(secrets)].sort((a, b) => b.length - a.length)
  const redact = unique.length
    ? text => {
        let clean = String(text)
        for (const secret of unique) clean = clean.replaceAll(secret, '[REDACTED]')
        return clean
      }
    : text => String(text)
  redact.exactJson = exactJson
  redact.explicitNumbers = explicitNumbers
  return redact
}

function redactJsonValue(value, redact) {
  if (typeof value === 'string') return redact(value)
  if (typeof value === 'number' && redact.explicitNumbers?.has(value)) return '[REDACTED]'
  if (value && typeof value === 'object') {
    if (redact.exactJson?.size && redact.exactJson.has(canonicalJson(value))) return '[REDACTED]'
    if (Array.isArray(value)) return value.map(item => redactJsonValue(item, redact))
    const out = {}
    for (const [k, v] of Object.entries(value)) out[redact(k)] = redactJsonValue(v, redact)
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
