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
  'password', 'passwords', 'passphrase', 'cookie', 'cookies', 'credential', 'credentials', 'bearer', 'jwt', 'pin', 'pins',
  'apikey', 'authtoken', 'accesstoken', 'refreshtoken', 'idtoken', 'secretkey', 'privatekey', 'sessionkey',
  'clientsecret', 'authkey', 'passkey'])
const configSuffixWords = new Set(['enabled', 'disabled', 'mode', 'count', 'limit', 'max', 'min', 'timeout', 'port',
  'level', 'debug', 'verbose', 'format', 'length', 'size', 'window', 'budget', 'usage', 'type', 'kind',
  'name', 'names', 'path', 'dir', 'file', 'branch', 'author', 'scope', 'scopes', 'scheme', 'algorithm',
  'issuer', 'audience', 'ttl', 'expiry', 'expires', 'expiresin', 'header', 'headers', 'param', 'params',
  'field', 'fields', 'prefix', 'suffix', 'id', 'ids'])
const tokenCountPrefixes = new Set(['max', 'min', 'total', 'input', 'output', 'prompt', 'completion', 'context', 'cache', 'cached', 'reasoning'])
const genericUsers = new Set(['user', 'root', 'admin', 'git'])
const t3ContextualSecret = /^(T3_|T3CODE_).*(URL|HEADER|HEADERS|_CALL$)/i
const trivialBoolNull = /^(true|false|null)$/i
const trivialLiteral = /^(true|false|null|\d+)$/i
const bareClassifyWord = /^(?:unauthenticated|authentication|unauthori[sz]ed|forbidden|billing|status|retry-after|reached|credits|timed? ?out|ECONNRESET|temporar(?:y|ily)?|unavailable)$/i

function nameWords(name) {
  return String(name ?? '')
    .replace(/([A-Z]+)([A-Z][a-z])/g, '$1_$2')
    .replace(/([a-z0-9])([A-Z])/g, '$1_$2')
    .toLowerCase()
    .split(/[^a-z0-9]+/)
    .map(w => w.replace(/\d+$/, ''))
    .filter(Boolean)
}

function isSecretKey(name, insideSecret = false) {
  const words = nameWords(name)
  const last = words.at(-1)
  if (configSuffixWords.has(last)) return false
  if ((last === 'token' || last === 'tokens') && tokenCountPrefixes.has(words.at(-2))) return false
  return insideSecret || words.some(w => secretWords.has(w))
}

function isExplicitT3Secret(name) {
  return /^T3_ACP_MCP_AUTHORIZATION$/i.test(name) || (/^(T3_|T3CODE_)/i.test(name) && isSecretKey(name))
}

// Both passes must agree on header pairs and on inherited credential fields.
function isSecretField(node, key, insideSecret) {
  if (Object.hasOwn(node, 'value')) {
    const label = typeof node.name === 'string' ? 'name' : typeof node.key === 'string' ? 'key' : null
    if (key === label) return false
    if (key === 'value' && label && isSecretKey(node[label])) return true
  }
  return isSecretKey(key, insideSecret)
}

function decodePercent(text) {
  try { return decodeURIComponent(text) } catch { return text }
}

function decodeQueryValue(text) {
  return decodePercent(text.replace(/\+/g, ' '))
}

function makeReplacer(list) {
  const unique = [...new Set(list)].sort((a, b) => b.length - a.length)
  return text => {
    let clean = String(text)
    for (const secret of unique) clean = clean.replaceAll(secret, '[REDACTED]')
    return clean
  }
}

function canonicalJson(value) {
  if (Array.isArray(value)) return '[' + value.map(canonicalJson).join(',') + ']'
  if (value && typeof value === 'object')
    return '{' + Object.keys(value).sort().map(k => JSON.stringify(k) + ':' + canonicalJson(value[k])).join(',') + '}'
  return JSON.stringify(value)
}

export function createRedactor(env = process.env) {
  const longSecrets = []
  const shortSecrets = new Set()
  const classifySecrets = []
  const exactJson = new Set()
  const explicitNumbers = new Set()

  const addTextSecret = (value, {explicit = false} = {}) => {
    if (typeof value !== 'string') return
    const trimmed = value.trim()
    if (!trimmed || trivialBoolNull.test(trimmed)) return
    // Only promote a string to a numeric JSON secret when its canonical number
    // form matches the original string verbatim (so "0000" never registers 0).
    if (explicit && /^-?\d+(?:\.\d+)?$/.test(trimmed)) {
      const num = Number(trimmed)
      if (Number.isFinite(num) && String(num) === trimmed) {
        explicitNumbers.add(num)
        // A short PIN can also be a port, line number or HTTP status.
        if (String(Math.abs(num)).length < 6) return shortSecrets.add(value)
      }
    }
    if (trimmed.length < 4) {
      if (explicit) shortSecrets.add(value)
      return
    }
    const escaped = JSON.stringify(value).slice(1, -1)
    longSecrets.push(value)
    if (escaped !== value) longSecrets.push(escaped)
    if (trimmed.length >= 6 && !bareClassifyWord.test(trimmed)) {
      classifySecrets.push(value)
      if (escaped !== value) classifySecrets.push(escaped)
    }
  }

  const collectJsonLeaves = (node, insideSecret = false) => {
    if (typeof node === 'string' || Number.isFinite(node)) {
      if (insideSecret) addTextSecret(String(node), {explicit: true})
      return
    }
    if (Array.isArray(node)) { for (const item of node) collectJsonLeaves(item, insideSecret); return }
    if (!node || typeof node !== 'object') return
    for (const [k, v] of Object.entries(node)) collectJsonLeaves(v, isSecretField(node, k, insideSecret))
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
      const header = /^\s*([\w.-]+)\s*:\s*(.+?)\s*$/.exec(line)
      if (header && isSecretKey(header[1])) addTextSecret(header[2], {explicit: true})
    }
    // Extract query/fragment parameters on absolute, relative, scheme-less, or fragment URLs.
    for (const match of raw.matchAll(/[?&#]([^=&?#\s"',;]+)=([^&#\s"',;]+)/g)) {
      const decodedKey = decodeQueryValue(match[1])
      if (isSecretKey(decodedKey)) {
        addTextSecret(match[2], {explicit: true})
        addTextSecret(decodePercent(match[2]), {explicit: true})
        addTextSecret(decodeQueryValue(match[2]), {explicit: true})
      }
    }
    // Parse absolute URLs for userinfo (preserving literal '+' via decodeURIComponent) and query params.
    for (const urlMatch of raw.matchAll(/\b[a-z][a-z0-9+.-]*:\/\/[^\s"'<>]+/gi)) {
      try {
        const parsedUrl = new URL(urlMatch[0])
        if (parsedUrl.password) {
          addTextSecret(parsedUrl.password, {explicit: true})
          addTextSecret(decodePercent(parsedUrl.password), {explicit: true})
        } else if (parsedUrl.username && parsedUrl.username.length >= 6 && !genericUsers.has(parsedUrl.username.toLowerCase())) {
          addTextSecret(parsedUrl.username, {explicit: true})
          addTextSecret(decodePercent(parsedUrl.username), {explicit: true})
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

  const replaceLong = makeReplacer(longSecrets)
  // Match exact short values at assignments or header boundaries only. Reuse
  // the field classifier so that e.g. "author" and "pin_count" stay ordinary.
  const alternatives = [...shortSecrets].map(s => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('|')
  const assignment = shortSecrets.size && new RegExp(
    String.raw`(?<![\w.-])((?:["']?([\w.-]+)["']?[ \t]*[:=][ \t]*|(?:Bearer|Basic)[ \t]+)["']?)(${alternatives})(?=$|[\s"',;})\]&#])`, 'gi')
  const redact = text => {
    const clean = replaceLong(text)
    return assignment ? clean.replace(assignment, (match, prefix, name, value) =>
      (!name || isSecretKey(name)) && shortSecrets.has(value) ? prefix + '[REDACTED]' : match) : clean
  }
  redact.forClassify = makeReplacer(classifySecrets)
  redact.exactShortStrings = shortSecrets
  redact.exactJson = exactJson
  redact.explicitNumbers = explicitNumbers
  return redact
}

function redactJsonValue(value, redact, insideSecret = false) {
  if (typeof value === 'string') {
    if (insideSecret && redact.exactShortStrings?.has(value)) return '[REDACTED]'
    return redact(value)
  }
  if (typeof value === 'number') {
    if (redact.explicitNumbers?.has(value) && (insideSecret || String(Math.abs(value)).length >= 6)) return '[REDACTED]'
    return value
  }
  if (value && typeof value === 'object') {
    if (redact.exactJson?.size && redact.exactJson.has(canonicalJson(value))) return '[REDACTED]'
    if (Array.isArray(value)) return value.map(item => redactJsonValue(item, redact, insideSecret))
    const out = {}
    for (const [k, v] of Object.entries(value)) out[redact(k)] = redactJsonValue(v, redact, isSecretField(value, k, insideSecret))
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
