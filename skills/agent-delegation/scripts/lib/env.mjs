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
// Compact credential names share their suffix with the separated forms.
// Qualify "key" to avoid matching unrelated words such as "monkey".
const keyKinds = ['access', 'account', 'admin', 'api', 'app', 'auth', 'client', 'consumer', 'deploy', 'device', 'encryption', 'host',
  'license', 'master', 'pass', 'private', 'project', 'public', 'secret', 'server', 'service', 'session', 'shared', 'signing', 'ssh',
  'ssl', 'tls', 'user', 'webhook']
const plurals = words => words.flatMap(word => [word, word + 's'])
// These identify a credential after any prefix. The others need a known neighbor.
const strongWords = plurals(['authorization', 'bearer', 'cookie', 'credential', 'jwt', 'passphrase', 'password', 'pw', 'secret', 'token'])
const keyWords = plurals(['key'])
const credentialWords = new Set([...strongWords, ...keyWords, ...plurals(['auth', 'pin'])])
const isSecretWord = word => credentialWords.has(word) || /(?:token|secret|password|credential)s?$/.test(word)
const configSuffixWords = new Set(['enabled', 'disabled', 'mode', 'count', 'limit', 'max', 'min', 'timeout', 'port',
  'level', 'debug', 'verbose', 'format', 'length', 'size', 'window', 'budget', 'usage', 'type', 'kind',
  'name', 'names', 'path', 'dir', 'file', 'branch', 'author', 'scope', 'scopes', 'scheme', 'algorithm',
  'issuer', 'audience', 'ttl', 'expiry', 'expires', 'expiresin', 'prefix', 'suffix', 'meta', 'metadata'])
const tokenCountPrefixes = new Set(['max', 'min', 'total', 'input', 'output', 'prompt', 'completion', 'context', 'cache', 'cached', 'reasoning'])
// Everything a fused name may be made of, longest first.
const nameParts = [...new Set([...keyKinds, ...credentialWords, ...configSuffixWords, ...tokenCountPrefixes, 'refresh', 'id', 'ids', 'by'])]
  .sort((a, b) => b.length - a.length)
const genericUsers = new Set(['user', 'root', 'admin', 'git'])
const t3ContextualSecret = /^(T3_|T3CODE_).*(URL|HEADER|HEADERS|_CALL$)/i
const trivialLiteral = /^(true|false|null|\d+)$/i
const diagnosticWord = /^(?:unauthenticated|authentication|unauthori[sz]ed|forbidden|billing|status|retry-after|reached|credits|timed? ?out|ECONNRESET|temporar(?:y|ily)?|unavailable)$/i

const fusedCache = new Map()

// Split "secretid" like "secret_id". An unknown prefix may precede the known parts
// when they identify a credential on their own, as in "oauthclientsecretid".
// Keep other words intact, so "monkey" is not a key.
function splitFused(word) {
  // JSON repeats the same few field names many times.
  let parts = fusedCache.get(word)
  if (!parts) {
    if (fusedCache.size >= 1000) fusedCache.clear()
    fusedCache.set(word, parts = findParts(word))
  }
  return parts
}

function findParts(word) {
  // Only the end of a very long name matters.
  const first = Math.max(0, word.length - 64)
  const tails = {[word.length]: []}
  let found = [word]
  for (let start = word.length - 1; start >= first; start--) {
    const part = nameParts.find(part => tails[start + part.length] && word.startsWith(part, start))
    if (!part) continue
    const tail = tails[start] = [part, ...tails[start + part.length]]
    if (start === 0) found = tail
    else if (tail.some((part, i) => strongWords.includes(part) || keyWords.includes(part) && keyKinds.includes(tail[i - 1])))
      found = [word.slice(0, start), ...tail]
  }
  return found
}

function nameWords(name) {
  return String(name ?? '')
    .replace(/([A-Z]+)([A-Z][a-z])/g, '$1_$2')
    .replace(/([a-z0-9])([A-Z])/g, '$1_$2')
    .toLowerCase()
    .split(/[^a-z0-9]+/)
    .map(w => w.replace(/\d+$/, ''))
    .filter(Boolean)
    .flatMap(splitFused)
}

// "apiKeysByName" holds API keys, so only the words before "by" describe its values.
function credentialMapWords(words) {
  const by = words.lastIndexOf('by')
  return by > 0 && words.slice(0, by).some(isSecretWord) ? words.slice(0, by) : null
}

// Metadata ends inherited sensitivity. Its descendants need their own credential names.
function isSecretKey(name, insideSecret = false) {
  const allWords = nameWords(name)
  const words = credentialMapWords(allWords) ?? allWords
  const last = words.at(-1)
  if (configSuffixWords.has(last)) return false
  if ((last === 'id' || last === 'ids') && (words.length === 1 || ['key', 'token'].includes(words.at(-2)))) return false
  if ((last === 'token' || last === 'tokens') && tokenCountPrefixes.has(words.at(-2))) return false
  return Boolean(insideSecret) || words.some(isSecretWord) ||
    name.toLowerCase().split(/[^a-z0-9]+/).some(w => splitFused(w.replace(/\d+$/, '')).some(isSecretWord))
}

// The field names in a credential map are arbitrary, so they cannot mark metadata.
const fieldSensitivity = (name, insideSecret) =>
  isSecretKey(name, insideSecret) && (credentialMapWords(nameWords(name)) ? 'map' : true)

// The value of T3CODE_TOKEN_METADATA is not a credential, but may contain named ones.
const mayNestT3Secrets = name => /^(T3_|T3CODE_)/i.test(name) && nameWords(name).some(isSecretWord)

function isExplicitT3Secret(name) {
  return /^T3_ACP_MCP_AUTHORIZATION$/i.test(name) || (/^(T3_|T3CODE_)/i.test(name) && isSecretKey(name))
}

// Parse JSON into nodes with source positions, or return undefined when it is
// invalid. JSON.parse keeps only the last duplicate field, but the source holds
// every one. Explicit stacks here and below allow any nesting depth.
function parseNodes(text) {
  try { JSON.parse(text) } catch { return }
  const open = []
  let root, key
  const add = node => {
    const parent = open.at(-1)
    if (!parent) root = node
    else if (parent.items) parent.items.push(node)
    else if (key) { parent.fields.push({key, node}); key = undefined }
    else key = node
  }
  for (let i = 0; i < text.length; i++) {
    const ch = text[i]
    if (ch === '{' || ch === '[') {
      const node = {start: i, [ch === '{' ? 'fields' : 'items']: []}
      add(node)
      open.push(node)
    } else if (ch === '}' || ch === ']') {
      open.pop().end = i + 1
    } else if (!/[\s,:]/.test(ch)) {
      const start = i
      if (ch === '"') {
        for (i++; text[i] !== '"'; i++) if (text[i] === '\\') i++
      } else while (i + 1 < text.length && !/[\s,\]}]/.test(text[i + 1])) i++
      const raw = text.slice(start, i + 1)
      const value = JSON.parse(raw)
      // Large or zero-padded decimals keep their digits only in the source.
      add({start, end: i + 1, value, ...(typeof value === 'number' && {forms: [...new Set([raw, String(value)])]})})
    }
  }
  return root
}

// In ["--api-key","abc"] the flag names the argument after it.
const isFlaggedArgument = (flag, argument) => typeof flag === 'string' && /^--?\w[\w.-]*$/.test(flag) &&
  !/^--[a-z]/i.test(argument) && isSecretKey(flag)

// Visit containers before their children. Return false from visit to skip them.
function walkNodes(root, insideSecret, visit) {
  const pending = [[root, insideSecret]]
  while (pending.length) {
    const [node, sensitive] = pending.pop()
    if (visit(node, sensitive) === false) continue
    for (const [i, item] of (node.items ?? []).entries())
      pending.push([item, sensitive || isFlaggedArgument(node.items[i - 1]?.value, item.value)])
    if (node.fields) for (const field of jsonFields(node.fields, sensitive)) pending.push(field)
  }
}

// Collection and redaction must agree on header pairs and inherited credential fields.
function jsonFields(fields, insideSecret) {
  if (insideSecret === 'map') return fields.map(({node}) => [node, true])
  // Resolve a header record as a unit: "name" and "key" describe its "value" in any
  // order, and are not credentials themselves.
  const labels = fields.some(({key}) => /^value$/i.test(key.value)) ? [/^name$/i, /^key$/i].flatMap(pattern =>
    fields.filter(({key, node}) => pattern.test(key.value) && typeof node.value === 'string')) : []
  const label = labels.find(({node}) => isSecretKey(node.value)) ?? labels[0]
  return fields.map(field => {
    const name = label && /^value$/i.test(field.key.value) ? label.node.value : field.key.value
    return [field.node, !labels.includes(field) && fieldSensitivity(name, insideSecret)]
  })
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

const escapeRegExp = text => text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')

// Serialize nodes without formatting or field order. Leave out any text over the
// limit, so deep nesting does not copy ever longer strings.
function canonicalJson(root, limit = Infinity) {
  const order = [], canonical = new Map()
  walkNodes(root, false, node => { order.push(node) })
  for (const node of order.reverse()) {
    const fields = node.fields && [...new Map(node.fields.map(field => [field.key.value, field.node]))]
    const children = node.items ?? fields?.map(([, child]) => child) ?? []
    if (!children.every(child => canonical.has(child))) continue
    const text = node.items ? '[' + children.map(child => canonical.get(child)).join(',') + ']'
      : fields ? '{' + fields.sort(([a], [b]) => a < b ? -1 : 1)
        .map(([key, child]) => JSON.stringify(key) + ':' + canonical.get(child)).join(',') + '}'
        : JSON.stringify(node.value)
    if (text.length <= limit) canonical.set(node, text)
  }
  return canonical
}

export function createRedactor(env = process.env) {
  const longSecrets = []
  const contextualSecrets = new Set()
  const boundedSecrets = new Set()
  const known = new Set()
  const exactJson = new Set()

  const addTextSecret = (value, {explicit = false} = {}) => {
    if (typeof value !== 'string') return
    const trimmed = value.trim()
    if (!trimmed) return
    if (explicit) known.add(trimmed)
    // Long zero-padded numbers and short values mixing letters and digits are
    // distinctive enough to mask anywhere, but not inside a longer number or word.
    if (/^0\d{5,}$/.test(trimmed) || /^(?=.*[a-z])(?=.*\d)\S{4,5}$/i.test(trimmed)) {
      if (explicit) boundedSecrets.add(trimmed)
      return
    }
    // PINs, short words and diagnostic keywords may also occur in ordinary
    // prose, versions or status codes, with punctuation around them. Only
    // redact these at credential boundaries.
    const core = trimmed.replace(/^[-"'(\[]+|[.,;:!?)\]"']+$/g, '')
    if (trimmed.length < 4 || core.length <= 5 && /^(?:\w*|[\d.,:/-]+)$/.test(core) || diagnosticWord.test(core)) {
      if (explicit) contextualSecrets.add(trimmed)
      return
    }
    const escaped = JSON.stringify(value).slice(1, -1)
    longSecrets.push(value)
    if (escaped !== value) longSecrets.push(escaped)
  }

  for (const [key, raw] of Object.entries(env ?? {})) {
    if (typeof raw !== 'string' || !raw) continue
    const explicit = isExplicitT3Secret(key)
    const contextual = !explicit && t3ContextualSecret.test(key) && raw.length >= 6 && !trivialLiteral.test(raw.trim())
    if (!explicit && !contextual && !mayNestT3Secrets(key)) continue
    if (explicit || contextual) addTextSecret(raw, {explicit})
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
        } else if (parsedUrl.username && !genericUsers.has(parsedUrl.username.toLowerCase())) {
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
      const root = parseNodes(trimmed)
      if (root) {
        if (explicit || contextual) exactJson.add(canonicalJson(root).get(root))
        walkNodes(root, explicit && fieldSensitivity(key), ({value, forms = [value]}, sensitive) => {
          if (sensitive) for (const form of forms) addTextSecret(form, {explicit: true})
        })
      }
    }
  }

  const exactLimit = Math.max(0, ...[...exactJson].map(text => text.length))
  const replaceLong = makeReplacer(longSecrets)
  const bounded = boundedSecrets.size && new RegExp([...boundedSecrets]
    .map(s => /^\d+$/.test(s) ? `(?<!\\d)${s}(?!\\d)` : `(?<!\\w)${escapeRegExp(s)}(?!\\w)`).join('|'), 'g')
  const alternatives = [...contextualSecrets].sort((a, b) => b.length - a.length)
    .map(escapeRegExp).join('|')
  // Recognize assignments, CLI flags and authorization schemes. A sentence
  // terminator after the value is distinct from a longer token like abc.def.
  const assignment = contextualSecrets.size && new RegExp(
    String.raw`(?<![\w.-])((?:["']?([\w.-]+)["']?[ \t]*[:=][ \t]*|(--?\w[\w.-]*)(?:["']?\s*,\s*|[ \t]+)|(?:Bearer|Basic)[ \t]+)["']?)(${alternatives})(?=$|[\s"',;})\]&#]|[.!?:]+(?=\s|$))`, 'gi')
  const redactPlain = text => {
    let clean = replaceLong(text)
    if (bounded) clean = clean.replace(bounded, '[REDACTED]')
    // The host, path, query order and percent escapes can change in diagnostics.
    clean = clean.replace(/(\b[a-z][a-z0-9+.-]*:\/\/(?:[^@/?#:\s"'<>]*:)?)([^@/?#\s"'<>]+)@/gi,
      (match, prefix, value) => known.has(decodePercent(value)) ? prefix + '[REDACTED]@' : match)
    clean = clean.replace(/([?&#])([^=&?#\s"',;]+)=([^&#\s"',;)\]}]+)/g, (match, delimiter, name, value) => {
      if (!isSecretKey(decodeQueryValue(name))) return match
      const matches = v => known.has(decodeQueryValue(v)) || known.has(decodePercent(v))
      const candidate = matches(value) ? value : value.replace(/[.!?:]+$/, '')
      return matches(candidate) ? delimiter + name + '=[REDACTED]' + value.slice(candidate.length) : match
    })
    return assignment ? clean.replace(assignment, (match, prefix, name, flag, value) =>
      (!name && !flag || isSecretKey(name || flag)) && contextualSecrets.has(value) ? prefix + '[REDACTED]' : match) : clean
  }

  // Replace only the values and names that hold credentials. Keep the other source text.
  const redactJson = text => {
    const root = parseNodes(text)
    if (!root) return
    const canonical = exactJson.size && canonicalJson(root, exactLimit)
    const edits = []
    const replace = ({start, end}, clean) => { edits.push({start, end, clean: JSON.stringify(clean)}) }
    walkNodes(root, false, (node, sensitive) => {
      const {value} = node
      if (node.items || node.fields) {
        if (canonical && exactJson.has(canonical.get(node))) { replace(node, '[REDACTED]'); return false }
        for (const {key} of node.fields ?? []) {
          const clean = redactPlain(key.value)
          if (clean !== key.value) replace(key, clean)
        }
      } else if (typeof value === 'string') {
        const clean = sensitive && known.has(value.trim()) ? '[REDACTED]' : redact(value)
        if (clean !== value) replace(node, clean)
      } else {
        // Compare canonical strings so a zero-padded PIN never matches numeric 0.
        const name = (node.forms ?? [String(value)]).find(name => known.has(name))
        if (name && (sensitive || typeof value === 'number' && !contextualSecrets.has(name))) replace(node, '[REDACTED]')
      }
    })
    let clean = '', consumed = 0
    for (const edit of edits.sort((a, b) => a.start - b.start)) {
      clean += text.slice(consumed, edit.start) + edit.clean
      consumed = edit.end
    }
    return clean + text.slice(consumed)
  }

  const redact = text => known.size || longSecrets.length ? redactEmbeddedJson(String(text), redactPlain, redactJson) : String(text)
  // The same contextual rules preserve actual diagnostics while removing
  // credential values that would otherwise change the retry decision.
  redact.forClassify = redact
  return redact
}

// JSON in a receipt can have a prefix, a suffix, or multiple adjacent objects.
// Scan balanced fragments once and leave unrelated formatting untouched.
function redactEmbeddedJson(text, plain, structured) {
  let start = 0, depth = 0, quoted = false, consumed = 0, result = ''
  const jsonStart = /(?:\{\s*["}]|\[\s*(?:["{\[\]\d-]|true|false|null))/y
  for (let i = 0; i < text.length; i++) {
    const ch = text[i]
    if (quoted) {
      if (ch === '\\') i++
      else if (ch === '"') quoted = false
    } else if (ch === '{' || ch === '[') {
      // Logging prefixes such as "[warn: ..." need not be JSON themselves.
      jsonStart.lastIndex = i
      if (!depth && !jsonStart.test(text)) continue
      if (depth++ === 0) start = i
    } else if (depth && ch === '"') {
      quoted = true
    } else if (depth && (ch === '}' || ch === ']') && --depth === 0) {
      const fragment = text.slice(start, i + 1)
      const clean = structured(fragment)
      if (clean === undefined) continue
      // Keep plain-text matches spanning incidental fragments like "p[123]ss".
      if (clean === fragment) {
        if (fragment.length === text.length) return text
        continue
      }
      result += plain(text.slice(consumed, start)) + clean
      consumed = i + 1
    }
  }
  return result + plain(text.slice(consumed))
}

export function redactJsonLine(line, redact) {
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
