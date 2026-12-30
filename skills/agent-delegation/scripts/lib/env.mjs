import {dirname, resolve} from 'node:path'
import {classifyFailure} from './errors.mjs'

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
const nameParts = [...new Set([...keyKinds, ...credentialWords, ...configSuffixWords, ...tokenCountPrefixes, 'oauth', 'refresh', 'id', 'ids', 'by',
  'value', 'values', 'map', 'store', 'list', 'grouped', 'indexed', 'keyed'])]
  .sort((a, b) => b.length - a.length)
const genericUsers = new Set(['user', 'root', 'admin', 'git'])
const t3ContextualSecret = /^(T3_|T3CODE_).*(URL|HEADER|HEADERS|_CALL$)/i
const trivialLiteral = /^(true|false|null|\d+)$/i
// The words of classifyFailure's own patterns, and the words around them in ordinary messages.
const failureWords = new Set(('unauthenticated authentication unauthorized unauthorised forbidden billing not logged in invalid api key missing scope http status code ' +
  'retry after quota usage rate limit limited reached out of credits timed time timeout econnreset temporary temporarily unavailable').split(' '))
const messageWords = new Set([...failureWords, ...('a an the is was are has have been be to for on at by with your you this that it please try again later now error errors ' +
  'fail failed failure denied access required request requests too many exceeded account suspended disabled expired insufficient service server bad gateway internal ' +
  'overloaded connection reset closed network upstream user login permission permissions credential credentials token session model due seconds second s ms plan limits').split(' ')])

// Masking an ordinary failure message could change a retry decision. A credential
// such as "demo-unauthorized-123" contains other words, so it is not one.
function isDiagnostic(text) {
  const words = text.toLowerCase().split(/[^a-z0-9]+/).filter(Boolean)
  const mayCount = words.some(word => /^(?:http|status|code|after)$/.test(word))
  const consistsOf = set => words.length > 0 && words.every(word => set.has(word) || mayCount && /^\d{1,3}$/.test(word))
  return consistsOf(failureWords) || consistsOf(messageWords) && classifyFailure(text).kind !== 'failed'
}

// PINs, short words and diagnostic phrases may also occur in ordinary prose,
// versions or status codes, with punctuation around them.
function isAmbiguous(text) {
  if (isBounded(text)) return false
  const core = text.replace(/^[-"'(\[]+|[.,;:!?)\]"']+$/g, '')
  return text.length < 4 || text.length <= 7 && core.length <= 5 && /^(?:\w*|[\d.,:/-]+)$/.test(core) || isDiagnostic(core)
}

// Long zero-padded numbers and short values mixing letters and digits are
// distinctive enough to mask anywhere, but not inside a longer number or word.
const isLongNumber = text => /^(?:-?\d{6,}(?:\.\d+)?|-?\d+\.\d{4,})$/.test(text)
const isBounded = text => isLongNumber(text) || /^(?=.*[a-z])(?=.*\d)\S{4,5}$/i.test(text)

// The same rule for a command line, also when printed as a list.
const isAfterTerminator = (text, index) =>
  /(?:^|[\s"',])--["']?[\s,]+(?=["']?-)[^\r\n]*$/.test(text.slice(Math.max(0, index - 1000), index) + '-')

const givenWords = 'provided|supplied|given|received|entered|submitted|specified|configured|passed|sent|used|value|set|changed|now|to|as|is|was|equals'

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
  if (word.length > 128) return [word.slice(0, -128), ...findParts(word.slice(-128))]
  // The dimension after "by" can be any word, as in "apikeysbyprovider".
  for (let by = word.indexOf('by', 1); by > 0 && by + 2 < word.length; by = word.indexOf('by', by + 1)) {
    const head = findKnownParts(word.slice(0, by)), dimension = word.slice(by + 2)
    if (!head.some(part => credentialWords.has(part))) continue
    const suffix = [...configSuffixWords].find(suffix => suffix.length >= 4 && dimension.length > suffix.length && dimension.endsWith(suffix))
    const parts = findKnownParts(dimension)
    return [...head, 'by', ...(parts.length === 1 && suffix ? [dimension.slice(0, -suffix.length), suffix] : parts)]
  }
  return findKnownParts(word)
}

function findKnownParts(word) {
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
    // A number separates words like punctuation does, as in "apikey2value".
    .split(/[^a-z]+/)
    .filter(Boolean)
    .flatMap(splitFused)
}

const attribution = /^(?:added|approved|changed|created|deleted|generated|granted|issued|modified|owned|provided|removed|requested|revoked|rotated|set|updated|used|verified)$/

// "secretValuesByName" holds secrets, so only the words before "by" describe its values.
// Any words can name the dimension of an object or list. For a plain value, a final
// metadata word describes it instead: "apiKeysByNamePath" is a path.
function credentialMapWords(words, container) {
  const by = words.lastIndexOf('by'), last = words.at(-1), dimensions = words.length - by - 1
  if (by < 1 || !dimensions || !words.slice(0, by).some(isSecretWord) || attribution.test(words[by - 1])) return null
  if (container ? /^(?:meta|metadata|count|usage)$/.test(last) : dimensions > 1 && configSuffixWords.has(last)) return null
  return words.slice(0, by)
}

// Metadata ends inherited sensitivity. Its descendants need their own credential names.
function isSecretKey(name, insideSecret = false, container = false) {
  const allWords = nameWords(name)
  const words = credentialMapWords(allWords, container) ?? allWords
  const last = words.at(-1)
  if (configSuffixWords.has(last) || last === 'by') return false
  if ((last === 'id' || last === 'ids') && (words.length === 1 || ['key', 'token'].includes(words.at(-2)))) return false
  if ((last === 'token' || last === 'tokens') && tokenCountPrefixes.has(words.at(-2))) return false
  return Boolean(insideSecret) || words.some(isSecretWord) ||
    nameWords(name.toLowerCase()).some(isSecretWord)
}

// The field names in a credential map are arbitrary, so they cannot mark metadata.
const fieldSensitivity = (name, insideSecret, container) =>
  isSecretKey(name, insideSecret, container) && (container && credentialMapWords(nameWords(name), container) ? 'map' : true)

// The value of T3CODE_TOKEN_METADATA is not a credential, but may contain named ones.
const mayNestT3Secrets = name => /^(T3_|T3CODE_)/i.test(name) && nameWords(name).some(isSecretWord)

function isExplicitT3Secret(name, container) {
  return /^T3_ACP_MCP_AUTHORIZATION$/i.test(name) || (/^(T3_|T3CODE_)/i.test(name) && isSecretKey(name, false, container))
}

// Return equal text for equal numbers, however they are written and however many
// digits they have, or undefined for text that is not a JSON number.
function exactNumber(text) {
  const match = /^(-?)(0|[1-9]\d*)(?:\.(\d+))?(?:e([+-]?\d{1,18}))?$/i.exec(text)
  if (!match) return
  const [, sign, whole, fraction = '', exponent = '0'] = match
  const digits = whole + fraction
  let start = 0, end = digits.length
  while (digits[start] === '0') start++
  while (end > start && digits[end - 1] === '0') end--
  return start === end ? '0' : `${sign}${digits.slice(start, end)}e${BigInt(exponent) - BigInt(fraction.length) + BigInt(digits.length - end)}`
}

// Logs mark cut-off text in many ways, such as "abc..." or "abc [truncated]".
// The cut can also fall within an escape.
const beforeCut = text => text.replace(/\s*(?:\.{3}|…|[[(<]\s*truncated)[^]*$/i, '').replace(/\\+(?:u[\da-f]{0,3})?$/i, '')

// Read one JSON string, number or literal. Mark it partial when the text ends with it.
function parseScalar(text, start) {
  if (text[start] !== '"') {
    const token = /-?(?:0|[1-9]\d*)(?:\.\d+)?(?:e[+-]?\d+)?|true|false|null/iy
    token.lastIndex = start
    const raw = token.exec(text)?.[0], end = start + raw?.length
    if (!raw || end < text.length && !/^(?:[\s,\]}…]|\.{3})/.test(text.slice(end, end + 3))) return
    let value
    try { value = JSON.parse(raw) } catch { return }
    // Large or zero-padded decimals keep their digits only in the source.
    return {start, end, value, partial: end === text.length, ...(typeof value === 'number' && {raw, exact: exactNumber(raw)})}
  }
  for (let i = start + 1; i < text.length; i++) {
    if (text[i] === '\\') i++
    else if (text[i] < ' ') return
    else if (text[i] === '"') {
      try { return {start, end: i + 1, value: JSON.parse(text.slice(start, i + 1))} } catch { return }
    }
  }
  return {start, end: text.length, value: stringView(text, start + 1, text.length).text, partial: true}
}

// Parse the JSON container at `from` into nodes with source positions, up to its end or
// the first text that is not JSON. A container that did not end stays marked open.
// JSON.parse keeps only the last duplicate field, but the source holds every one.
// Explicit stacks here and below allow any nesting depth.
function parseNodes(text, from = 0) {
  const open = [], scalars = []
  let root, key, i = from, next = 'value'
  const add = node => {
    const parent = open.at(-1)
    if (!parent) root = node
    else if (parent.items) parent.items.push(node)
    else parent.fields.push({key, node})
  }
  for (; i < text.length; i++) {
    const ch = text[i], parent = open.at(-1), isKey = next === 'key' || next === 'first key'
    if (ch === ' ' || ch === '\n' || ch === '\r' || ch === '\t') continue
    if (next === 'colon') {
      if (ch !== ':') break
      next = 'value'
    } else if (next === 'comma' && ch === ',') next = parent.fields ? 'key' : 'value'
    else if (['comma', 'first key', 'first item'].includes(next) && ch === (parent.fields ? '}' : ']')) {
      Object.assign(open.pop(), {open: false, end: i + 1})
      if (!open.length) return {root, scalars, end: i + 1, complete: true}
      next = 'comma'
    } else if (next === 'comma') break
    else if (!isKey && (ch === '{' || ch === '[')) {
      const node = {start: i, open: true, [ch === '{' ? 'fields' : 'items']: []}
      add(node)
      open.push(node)
      next = ch === '{' ? 'first key' : 'first item'
    } else {
      const node = parseScalar(text, i)
      if (!node || isKey && (node.partial || typeof node.value !== 'string')) break
      scalars.push(node)
      if (isKey) key = node
      else add(node)
      next = isKey ? 'colon' : 'comma'
      i = node.end - 1
    }
  }
  // A number right before the cut can be incomplete.
  const last = scalars.at(-1)
  if (last?.raw && !text.slice(last.end, i).trim()) last.partial = true
  return {root, scalars, end: Math.max(i, from + 1), complete: false}
}

// Read a list as command arguments: "--api-key", "abc" or "--api-key=abc". Lists of
// "API_KEY=abc" or "X-API-Key: abc" name their values the same way. Options directly
// after "--" are positional text, but "-- tool --api-key abc" runs another command.
function argumentSecrets(items) {
  const secrets = items.map(() => false)
  for (let i = 0; i < items.length; i++) {
    const {value} = items[i]
    if (typeof value !== 'string') continue
    if (value === '--' && /^-/.test(items[i + 1]?.value)) {
      for (const item of items.slice(i + 1)) item.positional = true
      break
    }
    const inline = /^(--?\w[\w.-]*=|\w[\w.-]*(?:=|:\s*)(?=(?:(?:Bearer|Basic)\s+)?\S+$))/i.exec(value)?.[0]
    if (inline) {
      if (inline.length < value.length && isSecretKey(inline.replace(/[=:]\s*$/, ''))) secrets[i] = {inline: inline.length}
    } else if (/^--?\w[\w.-]*$/.test(value) && isSecretKey(value) && i + 1 < items.length && !/^--(?:$|[a-z])/i.test(items[i + 1].value)) {
      secrets[++i] = true
    }
  }
  return secrets
}

// Visit containers before their children. Return false from visit to skip them.
function walkNodes(root, insideSecret, visit) {
  const pending = [[root, insideSecret]]
  while (pending.length) {
    const [node, sensitive] = pending.pop()
    if (visit(node, sensitive) === false) continue
    const secrets = node.items && !sensitive ? argumentSecrets(node.items) : []
    for (const [i, item] of (node.items ?? []).entries()) {
      if (node.records) item.records = true
      pending.push([item, sensitive || secrets[i]])
    }
    if (node.fields) for (const field of jsonFields(node, sensitive)) pending.push(field)
  }
}

const recordList = /^(?:headers?|env|environment|variables|params|parameters|query|options|settings|properties|attributes|labels|tags)$/i
const descriptorWords = new Set([...nameParts, ...('x http header request response record field custom default rate retry after quota billing status code version value ' +
  'env environment region zone tenant org organization workspace team role group owner email url uri endpoint origin referer method agent content accept ' +
  'encoding language charset cache control date time ms seconds trace span correlation parent state flags label title description category priority model provider').split(' ')])

// "X-API-Key-2" and "x-b3-traceid" have the form of a name. "f7X-3Qm8v" does not.
const isNameShaped = text => text.length <= 64 && /^[a-z]+\d{0,2}[a-z]*(?:[-_. ](?:[a-z]+\d{0,2}[a-z]*|\d{1,2}))*$/i.test(text)

// A name can only be told from a credential such as "opal-cascade-copper" by its words.
function isDescriptor(text) {
  const words = nameWords(text)
  return words.every(word => descriptorWords.has(word)) || isSecretKey(text) && isSecretWord(words.at(-1))
}

// Collection and redaction must agree on header pairs and inherited credential fields.
function jsonFields({fields, records: inRecordList, open}, insideSecret) {
  if (insideSecret === 'map') return fields.map(({node}) => [node, true])
  // In a header record "name" or "key" describes "value", in any order. Beside a
  // name, "key" is a credential unless its words or the enclosing list show otherwise.
  const strings = pattern => fields.filter(({key, node}) => pattern.test(key.value) && typeof node.value === 'string')
  const isRecord = fields.some(({key}) => /^value$/i.test(key.value))
  const names = isRecord ? strings(/^name$/i) : []
  const nameValueWords = new Set(names.flatMap(({node}) => nameWords(node.value)))
  const keys = isRecord ? strings(/^key$/i).filter(({node: {value}}) => isNameShaped(value) &&
    (!names.length || inRecordList || isDescriptor(value) || nameWords(value).every(word => nameValueWords.has(word)))) : []
  const labels = [...names, ...keys]
  const label = labels.find(({node}) => isSecretKey(node.value)) ?? labels[0]
  return fields.map(field => {
    const name = label && /^value$/i.test(field.key.value) ? label.node.value : field.key.value
    if (recordList.test(field.key.value)) field.node.records = true
    // The missing part of a truncated record may hold the label of its value.
    if (open && /^value$/i.test(field.key.value) && !labels.some(({node}) => isSecretKey(node.value))) return [field.node, true]
    return [field.node, !labels.includes(field) && fieldSensitivity(name, insideSecret, !('value' in field.node))]
  })
}

function decodePercent(text) {
  try { return decodeURIComponent(text) } catch { return text }
}

function decodeQueryValue(text) {
  return decodePercent(text.replace(/\+/g, ' '))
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
    if (node.open || !children.every(child => canonical.has(child))) continue
    const text = node.items ? '[' + children.map(child => canonical.get(child)).join(',') + ']'
      : fields ? '{' + fields.sort(([a], [b]) => a < b ? -1 : 1)
        .map(([key, child]) => JSON.stringify(key) + ':' + canonical.get(child)).join(',') + '}'
        : node.exact ?? JSON.stringify(node.value)
    if (text.length <= limit) canonical.set(node, text)
  }
  return canonical
}

export function createRedactor(env = process.env) {
  const longSecrets = []
  const contextualSecrets = new Set()
  const boundedSecrets = new Set()
  const known = new Set()
  // Exact numeric credentials, and whether they are masked without a credential label.
  const numbers = new Map()
  const exactJson = new Set()

  const addTextSecret = (value, {explicit = false, labelled = false} = {}) => {
    if (typeof value !== 'string') return
    const trimmed = value.trim()
    if (!trimmed) return
    if (explicit) known.add(trimmed)
    const needsLabel = labelled || isAmbiguous(trimmed)
    const exact = exactNumber(trimmed)
    if (explicit && exact) numbers.set(exact, numbers.get(exact) || !needsLabel)
    if (needsLabel) {
      if (explicit) contextualSecrets.add(trimmed)
      return
    }
    if (isBounded(trimmed)) {
      if (explicit) boundedSecrets.add(trimmed)
      return
    }
    longSecrets.push(trimmed)
  }

  // Padding does not make a number more distinctive, so every spelling needs a label
  // when the shortest one does. JavaScript prints large numbers rounded: only a label
  // ties that text to the credential, because other numbers round to it too.
  const addNumberSecret = ({value, raw, exact}) => {
    const short = String(value), lossy = exactNumber(short) !== exact
    const labelled = !lossy && isAmbiguous(short)
    addTextSecret(raw, {explicit: true, labelled})
    if (short !== raw) addTextSecret(short, {explicit: true, labelled: lossy || labelled})
  }

  for (const [key, raw] of Object.entries(env ?? {})) {
    if (typeof raw !== 'string' || !raw) continue
    const container = /^\s*[{[]/.test(raw)
    const explicit = isExplicitT3Secret(key, container)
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
      const {root, end, complete} = parseNodes(trimmed)
      if (complete && end === trimmed.length) {
        root.records = /headers?$/i.test(key)
        // A short value like "[401]" needs a credential label here too.
        if ((explicit || contextual) && !contextualSecrets.has(trimmed)) exactJson.add(canonicalJson(root).get(root))
        walkNodes(root, explicit && fieldSensitivity(key, false, true), (node, sensitive) => {
          const {value} = node
          if (sensitive?.inline) addTextSecret(value.slice(sensitive.inline), {explicit: true})
          else if (sensitive && node.exact) addNumberSecret(node)
          else if (sensitive) addTextSecret(value, {explicit: true})
        })
      }
    }
  }

  const exactLimit = Math.max(0, ...[...exactJson].map(text => text.length))
  const uniqueLong = [...new Set(longSecrets)]
  const mixed = [...boundedSecrets].filter(secret => !isLongNumber(secret)).sort((a, b) => b.length - a.length)
  const bounded = mixed.length && new RegExp(`(?<!\\w)(?:${mixed.map(escapeRegExp).join('|')})(?!\\w)`, 'g')
  const hasLongNumber = mixed.length < boundedSecrets.size || [...numbers.values()].includes(true)
  // Compare a complete number, so 1234567 is not found in 1234567.9, 1234567e4 or -1234567.
  // A hyphen after a word, as in "id-1234567", is not a sign.
  const numberText = String.raw`(?:(?<![\w)\]])-)?\d+(?:\.\d+)*(?:e[+-]?\d+)?`
  const isLongNumberSecret = text => numbers.get(exactNumber(text)) || boundedSecrets.has(text.replace(/^-(?=0\d)/, ''))
  const isKnown = text => known.has(text) || numbers.has(exactNumber(text))
  const alternatives = [...contextualSecrets].sort((a, b) => b.length - a.length)
    .map(escapeRegExp).join('|')
  // Recognize assignments, phrases such as "API key provided: abc", "token 'abc'" or
  // "password is abc", CLI flags and authorization schemes. A sentence terminator
  // after the value is distinct from a longer token like abc.def.
  const space = String.raw`[^\S\r\n]`
  const assignment = contextualSecrets.size && new RegExp(
    String.raw`((?<![\w.-])(?:["']?([\w.-]+)["']?(?:${space}+(?:${givenWords})){0,3}(?:${space}*(?:=>|[:=]{1,3})${space}*|${space}+(?=["'\x60])|(?<=${space}(?:is|was|now|to|as|equals))${space}+)|(--?\w[\w.-]*)(?:["']?\s*,\s*|${space}+)|(?:Bearer|Basic)${space}+)["'\x60]?)(${alternatives}|${numberText})(?=$|[\s"'\x60,;})\]&#]|[.!?:]+(?=[\s"'\x60)]|$))`, 'gi')
  // Every rule reads the original text, so masking one value cannot hide the
  // label that identifies another.
  const plainEdits = (source, positional) => decodedViews(source).flatMap(view => viewEdits(view, positional))
  const viewEdits = ({text, sourceAt, undecided}, positional) => {
    const edits = []
    const mask = (start, value) => { edits.push({start: sourceAt(start), end: sourceAt(start + value.length), clean: '[REDACTED]'}) }
    for (const secret of uniqueLong)
      for (let i = text.indexOf(secret); i >= 0; i = text.indexOf(secret, i + secret.length)) mask(i, secret)
    if (bounded) for (const {index, 0: value} of text.matchAll(bounded))
      if (!undecided(index, index + value.length)) mask(index, value)
    if (hasLongNumber) for (const {index, 0: value} of text.matchAll(new RegExp(`(?<!\\d\\.?)${numberText}`, 'gi')))
      if (isLongNumberSecret(value) && !undecided(index, index + value.length)) mask(index, value)
    // The host, path, query order and percent escapes can change in diagnostics.
    for (const {index, 1: prefix, 2: value} of text.matchAll(/((?<![a-z0-9+.-])[a-z0-9+.-]+:\/\/(?:[^@/?#:\s"'<>]*:)?)([^@/?#\s"'<>]+)@/gi))
      if (known.has(decodePercent(value))) mask(index + prefix.length, value)
    for (const {index, 1: prefix, 2: name, 3: value} of text.matchAll(/([?&#]([^=&?#\s"',;]+)=)([^&#\s"',;)\]}]+)/g)) {
      if (!isSecretKey(decodeQueryValue(name))) continue
      const matches = v => known.has(decodeQueryValue(v)) || known.has(decodePercent(v))
      const candidate = matches(value) ? value : value.replace(/[.!?:]+$/, '')
      if (matches(candidate)) mask(index + prefix.length, candidate)
    }
    if (assignment) for (const {index, 1: prefix, 2: name, 3: flag, 4: value} of text.matchAll(assignment)) {
      const isOption = flag || name?.startsWith('-')
      if (isOption && (positional && index === 0 || isAfterTerminator(text, index))) continue
      if ((!name && !flag || isSecretKey(name || flag)) && (contextualSecrets.has(value) || numbers.has(exactNumber(value)))) mask(index + prefix.length, value)
    }
    return edits
  }
  // Replace only the values and names that hold credentials. Keep the other source text.
  const jsonEdits = (text, root) => {
    const canonical = exactJson.size && canonicalJson(root, exactLimit)
    const edits = []
    const replace = ({start, end}, clean) => { edits.push({start, end, clean}) }
    // Edit inside a string through its decoded text, so its other escapes stay as written.
    const replaceInString = (node, inner) => {
      if (!inner.length) return
      const {sourceAt} = stringView(text, node.start + 1, node.partial ? node.end : node.end - 1)
      for (const {start, end, clean} of inner) replace({start: sourceAt(start), end: sourceAt(end)}, JSON.stringify(clean).slice(1, -1))
    }
    walkNodes(root, false, (node, sensitive) => {
      const {value} = node
      if (node.items || node.fields) {
        if (canonical && exactJson.has(canonical.get(node))) { replace(node, '"[REDACTED]"'); return false }
        for (const {key} of node.fields ?? []) replaceInString(key, plainEdits(key.value))
      } else if (typeof value === 'string') {
        const start = sensitive?.inline ?? 0
        const secret = node.partial ? beforeCut(value.slice(start)) : value.slice(start), trimmed = secret.trim()
        // A truncated value can end within the credential.
        const isSecret = sensitive && trimmed && (isKnown(trimmed) || node.partial && [...known].some(text => text.startsWith(trimmed)))
        replaceInString(node, isSecret ? [{start, end: start + secret.length, clean: '[REDACTED]'}] : textEdits(value, node.positional))
      } else if (node.exact) {
        // Compare exact numbers so a zero-padded PIN never matches numeric 0.
        const isPrefix = sensitive && node.partial && [...known].some(text => text.startsWith(node.raw))
        if (isPrefix || (sensitive ? isKnown(node.raw) : numbers.get(node.exact))) replace(node, '"[REDACTED]"')
      } else if (sensitive && known.has(String(value))) replace(node, '"[REDACTED]"')
    })
    return edits
  }

  // JSON in a receipt can have a prefix, a suffix or several objects, and can be cut off.
  const textEdits = (text, positional) => {
    const edits = [], checked = []
    // Logging prefixes such as "[warn: ..." need not be JSON themselves.
    const jsonStart = /\{\s*["}]|\[\s*(?:["{\[\]\d-]|true|false|null)/g
    for (let match; (match = jsonStart.exec(text));) {
      const {root, scalars, end, complete} = parseNodes(text, match.index)
      for (const edit of jsonEdits(text, root)) edits.push(edit)
      if (complete && end - match.index === text.length) return edits
      if (complete) checked.push({start: root.start, end, whole: true})
      else for (const scalar of scalars) checked.push(scalar)
      jsonStart.lastIndex = end
    }
    // JSON values were checked in full, so a match inside one is only part of a number or
    // name. A match may still cover a whole fragment or more, like "p[123]ss".
    let next = 0
    for (const edit of plainEdits(text, positional).sort((a, b) => a.start - b.start)) {
      while (checked[next]?.end <= edit.start) next++
      const {start, end, whole} = checked[next] ?? {}
      const inside = start <= edit.start && edit.end <= end && !(whole && edit.end - edit.start === end - start)
      if (!inside) edits.push(edit)
    }
    return edits
  }

  const redact = input => {
    const text = String(input)
    return known.size || longSecrets.length ? applyEdits(text, textEdits(text)) : text
  }
  // The same contextual rules preserve actual diagnostics while removing
  // credential values that would otherwise change the retry decision.
  redact.forClassify = redact
  return redact
}

const jsonEscape = String.raw`\\(?:["\\/bfnrt]|u[\da-f]{4})`
const percentEscape = '(?:%[\\da-f]{2})+'

// Decode every escape and remember where each decoded character started.
function decodeView({text, sourceAt}, escape, decode) {
  if (!/[\\%]/.test(text)) return {text, sourceAt}
  const starts = []
  let decoded = '', consumed = 0
  const copy = end => { for (; consumed < end; consumed++) { decoded += text[consumed]; starts.push(sourceAt(consumed)) } }
  for (const {index, 0: match} of text.matchAll(new RegExp(escape, 'gi'))) {
    copy(index)
    for (const [offset, char] of decode(match)) {
      for (let i = 0; i < char.length; i++) starts.push(sourceAt(index + offset))
      decoded += char
    }
    consumed = index + match.length
  }
  copy(text.length)
  starts.push(sourceAt(text.length))
  return {text: decoded, sourceAt: i => starts[i]}
}

function decodeJsonEscape(match) {
  try { return [[0, JSON.parse(`"${match}"`)]] } catch { return [[0, match]] }
}

// Decode the inside of a JSON string between two source positions.
const stringView = (text, start, end) =>
  decodeView({text: text.slice(start, end), sourceAt: i => start + i}, jsonEscape, decodeJsonEscape)

// Decode one UTF-8 character at a time. Keep bytes that are not valid UTF-8.
function decodePercentRun(run) {
  const chars = []
  for (let i = 0; i < run.length;) {
    const byte = parseInt(run.slice(i + 1, i + 3), 16)
    const size = 3 * (byte < 0xc0 ? 1 : byte < 0xe0 ? 2 : byte < 0xf0 ? 3 : 4)
    let char
    try { char = decodeURIComponent(run.slice(i, i + size)) } catch { /* not UTF-8 */ }
    chars.push([i, char ?? run.slice(i, i + 3)])
    i += char === undefined ? 3 : size
  }
  return chars
}

// An escape beside a match leaves its boundary undecided until the view that decodes
// that escape.
function boundaryCheck(text, escapes) {
  if (!escapes.length) return () => false
  const after = new RegExp(escapes.join('|'), 'iy'), before = new RegExp(`(?:${escapes.join('|')})$`, 'i')
  return (start, end) => {
    after.lastIndex = end
    return after.test(text) || before.test(text.slice(Math.max(0, start - 6), start))
  }
}

// Text can hold JSON strings inside percent-encoded text and the reverse, and
// truncated JSON no longer parses. Decode both kinds of escape in every order, a few
// levels deep, and keep each distinct result once.
function decodedViews(source) {
  const escapes = [[jsonEscape, decodeJsonEscape], [percentEscape, decodePercentRun]]
  const views = [{text: source, sourceAt: i => i, depth: 0}], seen = new Set([source])
  for (const view of views) {
    const present = view.depth < 5 ? escapes.filter(([escape]) => new RegExp(escape, 'i').test(view.text)) : []
    view.undecided = boundaryCheck(view.text, present.map(([escape]) => escape))
    for (const [escape, decode] of present) {
      const decoded = decodeView(view, escape, decode)
      if (seen.has(decoded.text) || views.length >= 24) continue
      seen.add(decoded.text)
      views.push({...decoded, depth: view.depth + 1})
    }
  }
  return views
}

// Apply edits by source position. Overlapping edits become one redaction.
function applyEdits(text, edits) {
  const merged = []
  // The sort is stable: a JSON edit precedes a plain match of the same range.
  for (const edit of edits.sort((a, b) => a.start - b.start || b.end - a.end)) {
    const last = merged.at(-1)
    if (!last || edit.start >= last.end) merged.push({...edit})
    else if (edit.end > last.end) Object.assign(last, {end: edit.end, clean: '[REDACTED]'})
  }
  let clean = '', consumed = 0
  for (const edit of merged) {
    clean += text.slice(consumed, edit.start) + edit.clean
    consumed = edit.end
  }
  return clean + text.slice(consumed)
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
