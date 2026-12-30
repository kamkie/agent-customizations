// Read one cause from a failed client and decide whether a retry can help.

export const jsonLines = text => text.split(/\r?\n/).flatMap(line => {
  try {
    const value = JSON.parse(line)
    return value && typeof value === 'object' ? [value] : []
  } catch { return [] }
})

export function classifyFailure(message) {
  const text = String(message ?? '')
  const status = codes => new RegExp('(HTTP(/[\\d.]+)?|status( code)?)[ :]+(' + codes + ')\\b', 'i').test(text)
  if (/unauthenticated|not logged in|authentication|invalid api key|missing scope|unauthori[sz]ed|forbidden|billing/i.test(text) || status('401|403'))
    return {kind: 'access'}
  const delay = /retry-after:\s*(\d{1,2})\s*(?:s\b|$)/im.exec(text)
  if (delay && +delay[1] <= 30) return {kind: 'transient', retryAfterSeconds: +delay[1]}
  if (/quota|usage limit|limit reached|rate.limit|out of credits|(?<![\w-])429(?![\w-])|retry-after/i.test(text)) return {kind: 'quota'}
  if (/timed? ?out|ECONNRESET|temporar|unavailable/i.test(text) || status('50[0234]')) return {kind: 'transient'}
  return {kind: 'failed'}
}

// Codex errors nest differently in notifications, turns and RPC rejections, and
// encode some causes only as a structured kind. Spell those out.
function codexLines(value) {
  if (typeof value === 'string') return value.split(/\r?\n/)
  if (!value || typeof value !== 'object') return []
  const info = value.codexErrorInfo
  const kind = typeof info === 'string' ? info : (Object.keys(info ?? {})[0] ?? '')
  const httpStatus = info?.[kind]?.httpStatusCode
  let hint = ''
  if (kind === 'unauthorized') hint = 'authentication failed'
  else if (/(Limit|Budget)Exceeded$/.test(kind)) hint = 'quota exceeded'
  else if (/^(serverOverloaded|flexUnavailable|policyCapacityUnavailable|internalServerError)$/.test(kind)) hint = 'service unavailable'
  else if (httpStatus) hint = `HTTP ${httpStatus}`
  return [value.message, value.error, value.rpcData, value.additionalDetails, hint].flatMap(codexLines)
}

const lastLine = text => text.trim().split(/\r?\n/).at(-1)

const extractors = {
  claude({stdout = '', stderr = ''}) {
    const events = jsonLines(stdout)
    const end = events.findLast(e => e.type === 'result')
    if (end?.is_error) return end.result || end.errors?.map(e => e.message ?? e).join('\n') || end.subtype
    const error = events.findLast(e => e.type === 'error' || e.error)
    if (error && !end) return JSON.stringify(error.error || error.message)
    // Startup errors are plain lines. Model output only appears inside JSON events.
    return stdout.trim().split(/\r?\n/).findLast(line => line && !line.trimStart().startsWith('{')) || lastLine(stderr)
  },
  codex({errors = [], stderr = ''}) {
    const causes = errors.flatMap(codexLines).map(line => line.trim()).filter(Boolean)
    return [...new Set(causes)].join('\n') || lastLine(stderr)
  },
  agy({stdout = '', stderr = ''}) {
    const events = jsonLines(stdout)
    const end = events.findLast(e => e.event === 'result')?.result
    const failed = events.findLast(e => e.status && e.status !== 'SUCCESS')
    return end?.error || failed?.error || lastLine(stderr)
  },
  copilot({stdout = '', stderr = ''}) {
    const error = jsonLines(stdout).findLast(e => e.type === 'session.error')
    return error?.data?.message || lastLine(stderr)
  },
}

export function extractDiagnostic(transport, evidence) {
  const cause = extractors[transport](evidence)
  if (cause) return typeof cause === 'string' ? cause : JSON.stringify(cause)
  return evidence.code === undefined ? `${transport} failed without a reason` : `${transport} exited ${evidence.code}`
}
