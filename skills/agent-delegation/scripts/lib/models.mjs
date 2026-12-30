// The one table of model names, IDs, versions and providers.
export const ids = {
  astra: 'gpt-6.3-astra', astra62: 'gpt-6.2-astra', sol: 'gpt-6.2-sol',
  opus: 'claude-opus-5-6', sonnet: 'claude-sonnet-5-5', fable: 'claude-fable-5-2', haiku: 'claude-haiku-5-5',
  neon: 'gemini-4-neon', carbon: 'gemini-4-carbon', hydrogen: 'gemini-4-hydrogen',
}

// Antigravity and Copilot release a model line later than Claude Code does.
const routeIds = {
  agy: {opus: 'claude-opus-5-5'},
  copilot: {opus: 'claude-opus-5-5'},
}

// A short name means its model line at or above this version. `exact` pins one version.
const lines = {
  astra: {pattern: /^gpt-(\d{1,3}(?:-\d{1,3})*)-astra$/, min: [6, 3]},
  astra62: {pattern: /^gpt-(\d{1,3}(?:-\d{1,3})*)-astra$/, exact: [6, 2]},
  sol: {pattern: /^gpt-(\d{1,3}(?:-\d{1,3})*)-sol$/, min: [6, 2]},
  opus: {pattern: /^claude-opus-(\d{1,3}(?:-\d{1,3})*)$/, min: [5, 5]},
  sonnet: {pattern: /^claude-sonnet-(\d{1,3}(?:-\d{1,3})*)$/, min: [5, 5]},
  fable: {pattern: /^claude-fable-(\d{1,3}(?:-\d{1,3})*)$/, min: [5, 2]},
  haiku: {pattern: /^claude-haiku-(\d{1,3}(?:-\d{1,3})*)$/, min: [5, 5]},
  neon: {pattern: /^gemini-(\d{1,3}(?:-\d{1,3})*)-neon$/, min: [4]},
  carbon: {pattern: /^gemini-(\d{1,3}(?:-\d{1,3})*)-carbon$/, min: [4]},
  hydrogen: {pattern: /^gemini-(\d{1,3}(?:-\d{1,3})*)-hydrogen$/, min: [4]},
}

// Preferred transport first.
export const providers = {
  gpt: ['codex', 'copilot'], claude: ['claude', 'agy', 'copilot'], gemini: ['agy', 'copilot'],
}

const efforts = {
  claude: ['low', 'medium', 'high', 'xhigh', 'max'],
  codex: ['none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max', 'ultra'],
  agy: ['low', 'medium', 'high', 'xhigh'],
  copilot: ['none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'],
}

const known = name => Object.hasOwn(ids, name)

// Accepts a short name, an exact model ID, or a bare family name.
export function family(name) {
  if (Object.hasOwn(providers, name)) return name
  const id = known(name) ? ids[name] : name
  const prefix = /^(gpt|claude|gemini)-[A-Za-z0-9][A-Za-z0-9._-]*$/.exec(id ?? '')?.[1]
  if (!prefix) throw Error('Unknown model: ' + name)
  return prefix
}

function atLeast(observed, minimum) {
  for (let i = 0; i < Math.max(observed.length, minimum.length); i++) {
    const difference = (observed[i] ?? 0) - (minimum[i] ?? 0)
    if (difference) return difference > 0
  }
  return true
}

const normalize = (id, {stripDate = true} = {}) => {
  let clean = id.trim().toLowerCase()
    .replace(/\[[^\]]+\]$/, '')
    .replace(/-(low|medium|high|xhigh|max)$/, '')
  if (stripDate) clean = clean.replace(/-\d{8}$/, '')
  return clean.replace(/\./g, '-')
}

// A client that reports no model cannot contradict the request.
export function matchesModel(name, observed) {
  if (!observed) return true
  if (!Object.hasOwn(lines, name)) {
    const requested = normalize(name, {stripDate: false})
    const stripDate = !/-\d{8}$/.test(requested)
    return normalize(observed, {stripDate}) === requested
  }
  const clean = normalize(observed)
  const {pattern, min, exact} = lines[name]
  const version = pattern.exec(clean)?.[1].split('-').map(Number)
  if (!version) return false
  return exact ? version.join() === exact.join() : atLeast(version, min)
}

// Quota is shared inside a pool: Antigravity meters Gemini apart from the rest.
export function pool(route, name) {
  return route === 'agy' ? 'agy/' + (family(name) === 'gemini' ? 'google' : 'other') : route
}

export function formatRouteEffort(route, name, effort) {
  // Antigravity puts the effort in the model ID, so it always needs one.
  const named = route === 'agy' ? /-(low|medium|high|xhigh)$/.exec(name)?.[1] : null
  if (named && effort && named !== effort) throw Error(`${name} conflicts with effort "${effort}"`)
  const value = effort || named || (route === 'agy' ? 'medium' : null)
  if (value && !efforts[route].includes(value))
    throw Error(`Invalid effort "${value}" for ${route}. Expected ${efforts[route].join(', ')}`)
  return value
}

// The model argument in the form each client expects.
export function formatRouteModel(route, name, effort) {
  if (!providers[family(name)].includes(route)) throw Error(`${route} does not serve ${name}`)
  // Claude Code resolves its own aliases to the latest release of the line.
  if (route === 'claude' && known(name)) return name
  const id = routeIds[route]?.[name] ?? ids[name] ?? name
  if (route === 'copilot') return id.replace(/-(\d{1,3})-(\d{1,3})$/, '-$1.$2')
  if (route === 'agy') {
    const suffix = '-' + formatRouteEffort(route, name, effort)
    return id.endsWith(suffix) ? id : id + suffix
  }
  return id
}
