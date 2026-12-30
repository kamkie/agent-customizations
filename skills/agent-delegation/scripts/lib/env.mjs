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
const secretWords = new Set(['auth', 'authorization', 'token', 'tokens', 'secret', 'secrets', 'key', 'keys',
  'password', 'passwords', 'passphrase', 'cookie', 'cookies', 'credential', 'credentials', 'bearer', 'jwt', 'pin', 'pins'])
const configWords = new Set(['enabled', 'disabled', 'mode', 'count', 'limit', 'max', 'min', 'timeout', 'port',
  'level', 'debug', 'verbose', 'format', 'length', 'size', 'window', 'budget', 'usage', 'type', 'kind',
  'name', 'names', 'path', 'dir', 'file', 'branch', 'author'])
const genericUsers = new Set(['user', 'root', 'admin', 'git'])
const t3ContextualSecret = /^(T3_|T3CODE_).*(URL|HEADER|HEADERS|_CALL$)/i
const trivialBoolNull = /^(true|false|null)$/i
const trivialLiteral = /^(true|false|null|\d+)$/i

function nameWords(name) {
  return String(name ?? '').replace(/([a-z0-9])([A-Z])/g, '$1_$2').toLowerCase().split(/[^a-z0-9]+/).filter(Boolean)
}

function isSecretKey(name) {
  const words = nameWords(name)
  return words.some(w => secretWords.has(w)) && !words.some(w => configWords.has(w))
}

function isExplicitT3Secret(name) {
  return /^T3_ACP_MCP_AUTHORIZATION$/i.test(name) || (/^(T3_|T3CODE_)/i.test(name) && isSecretKey(name))
}

function safeDecode(text) {
  try { return decodeURIComponent(text.replace(/\+/g, ' ')) } catch { return text }
}

function canonicalJson(value) {
  if (Array.isArray(value)) return '[' + value.map(canonicalJson).join(',') + ']'
  if (value && typeof value === 'object')
    return '{' + Object.keys(value).sort().map(k => JSON.stringify(k) + ':' + canonicalJson(value[k])).join(',') + '}'
  return JSON.stringify(value)
}

export function createRedactor(env = process.env) {
  const secrets = []
  const classifySecrets = []
  const exactJson = new Set()
  const explicitNumbers = new Set()
  const addTextSecret = (value, {explicit = false} = {}) => {
    if (typeof value !== 'string') return
    const trimmed = value.trim()
    if (!trimmed || trivialBoolNull.test(trimmed)) return
    if (!explicit && trimmed.length < 4) return
    secrets.push(value)
    const escaped = JSON.stringify(value).slice(1, -1)
    if (escaped !== value) secrets.push(escaped)
    // Short 1-3 digit numbers (like "1" or "401") stay out of pre-classification
    // redaction so they cannot erase HTTP status codes or Retry-After delays.
    if (!/^\d{1,3}$/.test(trimmed)) {
      classifySecrets.push(value)
      if (escaped !== value) classifySecrets.push(escaped)
    }
    // Only promote a string to a numeric JSON secret when its canonical number
    // form matches the original string verbatim (so "0000" never registers 0).
    if (explicit && /^-?\d+(?:\.\d+)?$/.test(trimmed)) {
      const num = Number(trimmed)
      if (Number.isFinite(num) && String(num) === trimmed) explicitNumbers.add(num)
    }
  }
  const collectJsonLeaves = (node, insideSecret = false) => {
    if (typeof node === 'string') {
      if (insideSecret) addTextSecret(node, {explicit: true})
      return
    }
    if (typeof node === 'number') {
      if (insideSecret && Number.isFinite(node)) {
        explicitNumbers.add(node)
        if (String(node).length >= 4) addTextSecret(String(node), {explicit: true})
      }
      return
    }
    if (Array.isArray(node)) { for (const item of node) collectJsonLeaves(item, insideSecret); return }
    if (!node || typeof node !== 'object') return
    // Handle header/setting pair objects like {"name": "X-API-Key", "value": "..."}.
    const pairName = typeof node.name === 'string' ? node.name : typeof node.key === 'string' ? node.key : null
    const pairSecret = pairName !== null && isSecretKey(pairName) && Object.hasOwn(node, 'value')
    for (const [k, v] of Object.entries(node)) {
      const childSecret = insideSecret || isSecretKey(k) || (pairSecret && k === 'value')
      collectJsonLeaves(v, childSecret)
    }
  }
  for (const [key, raw] of Object.entries(env ?? {})) {
    if (typeof raw !== 'string' || !raw) continue
    const explicit = isExplicitT3Secret(key)
    const contextual = !explicit && t3ContextualSecret.test(key) && raw.length >= 6 && !trivialLiteral.test(raw.trim())
    if (!explicit && !contextual) continue
    addTextSecret(raw, {explicit})
    // Extract Bearer / Basic tokens and credential-named HTTP headers.
    for (const match of raw.matchAll(/\b(?:Bearer|Basic)\s+([^\s"',;]+)/gi)) addTextSecret(match[1], {explicit: true})
    for (const line of raw.split(/\r?\n/)) {
      const header = /^\s*([A-Za-z0-9-]+)\s*:\s*(.+?)\s*$/.exec(line)
      if (header && isSecretKey(header[1])) addTextSecret(header[2], {explicit: true})
    }
    // Extract query/fragment parameters on absolute, relative, scheme-less, or fragment URLs.
    for (const match of raw.matchAll(/[?&#]([^=&?#\s"',;]+)=([^&#\s"',;]+)/g)) {
      const decodedKey = safeDecode(match[1])
      if (isSecretKey(decodedKey)) {
        addTextSecret(match[2], {explicit: true})
        addTextSecret(safeDecode(match[2]), {explicit: true})
      }
    }
    // Parse absolute URLs for userinfo (password and token-style username) and query params.
    for (const urlMatch of raw.matchAll(/\b[a-z][a-z0-9+.-]*:\/\/[^\s"'<>]+/gi)) {
      try {
        const parsedUrl = new URL(urlMatch[0])
        if (parsedUrl.password) {
          addTextSecret(parsedUrl.password, {explicit: true})
          addTextSecret(safeDecode(parsedUrl.password), {explicit: true})
        } else if (parsedUrl.username && parsedUrl.username.length >= 6 && !genericUsers.has(parsedUrl.username.toLowerCase())) {
          addTextSecret(parsedUrl.username, {explicit: true})
          addTextSecret(safeDecode(parsedUrl.username), {explicit: true})
        }
        for (const [paramKey, paramVal] of parsedUrl.searchParams.entries()) {
          if (isSecretKey(paramKey)) {
            addTextSecret(paramVal, {explicit: true})
            addTextSecret(encodeURIComponent(paramVal), {explicit: true})
          }
        }
      } catch { /* not a valid URL */ }
    }
    const trimmed = raw.trim()
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        const parsed = JSON.parse(trimmed)
        if (parsed && typeof parsed === 'object') {
          exactJson.add(canonicalJson(parsed))
          collectJsonLeaves(parsed, explicit)
        }
      } catch { /* not JSON */ }
    }
  }
  const makeReplacer = list => {
    const unique = [...new Set(list)].sort((a, b) => b.length - a.length)
    return unique.length
      ? text => {
          let clean = String(text)
          for (const secret of unique) clean = clean.replaceAll(secret, '[REDACTED]')
          return clean
        }
      : text => String(text)
  }
  const redact = makeReplacer(secrets)
  redact.forClassify = makeReplacer(classifySecrets)
  redact.exactJson = exactJson
  redact.explicitNumbers = explicitNumbers
  return redact
}

function redactJsonValue(value, redact, insideSecret = false) {
  if (typeof value === 'string') return redact(value)
  if (typeof value === 'number') {
    if (redact.explicitNumbers?.has(value) && (insideSecret || String(Math.abs(value)).length >= 6)) return '[REDACTED]'
    return value
  }
  if (value && typeof value === 'object') {
    if (redact.exactJson?.size && redact.exactJson.has(canonicalJson(value))) return '[REDACTED]'
    if (Array.isArray(value)) return value.map(item => redactJsonValue(item, redact, insideSecret))
    const out = {}
    for (const [k, v] of Object.entries(value)) out[redact(k)] = redactJsonValue(v, redact, insideSecret || isSecretKey(k))
    return out
  }
  return value
}

export function redactJsonLine(line, redact) {
  const trimmed = String(line).trimStart()
  if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
    try { return JSON.stringify(redactJsonValue(JSON.parse(line), redact, false)) } catch { /* fall through */ }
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
