export const DEFAULT_MAX_ROUNDS = 5

export const matrix = {
  astra: ['opus', 'neon', 'sol'],
  sol: ['opus', 'neon', 'astra'],
  opus: ['astra', 'neon', 'sonnet'],
  sonnet: ['astra', 'neon', 'opus'],
  fable: ['astra', 'neon', 'opus'],
  gemini: ['opus', 'astra', 'sol'],
}

export const ids = {
  astra: 'gpt-6.3-astra', sol: 'gpt-6.2-sol', astra62: 'gpt-6.2-astra',
  opus: 'claude-opus-5-5', sonnet: 'claude-sonnet-5-5', fable: 'claude-fable-5-2',
  neon: 'gemini-4-neon', carbon: 'gemini-4-carbon', hydrogen: 'gemini-4-hydrogen',
}

const modelSpecs = {
  astra:    {pattern: /^gpt-(\d{1,3}(?:-\d{1,3})*)-astra$/, min: [6, 3]},
  astra62:  {pattern: /^gpt-(6-2)-astra$/, exact: [6, 2]},
  sol:      {pattern: /^gpt-(\d{1,3}(?:-\d{1,3})*)-sol$/, min: [6, 2]},
  opus:     {pattern: /^claude-opus-(\d{1,3}(?:-\d{1,3})*)$/, min: [5, 5]},
  sonnet:   {pattern: /^claude-sonnet-(\d{1,3}(?:-\d{1,3})*)$/, min: [5, 5]},
  fable:    {pattern: /^claude-fable-(\d{1,3}(?:-\d{1,3})*)$/, min: [5, 2]},
  neon:     {pattern: /^gemini-(\d{1,3}(?:-\d{1,3})*)-neon$/, min: [4]},
  carbon:   {pattern: /^gemini-(\d{1,3}(?:-\d{1,3})*)-carbon$/, min: [4]},
  hydrogen: {pattern: /^gemini-(\d{1,3}(?:-\d{1,3})*)-hydrogen$/, min: [4]},
}

function versionAtLeast(observed, minimum) {
  const len = Math.max(observed.length, minimum.length)
  for (let i = 0; i < len; i++) {
    const a = observed[i] ?? 0
    const b = minimum[i] ?? 0
    if (a !== b) return a > b
  }
  return true
}

export function matchesModel(name, observed) {
  if (!observed) return true
  const clean = observed.trim().toLowerCase()
    .replace(/\[[^\]]+\]$/, '')
    .replace(/-(low|medium|high|xhigh|max)$/, '')
    .replace(/-\d{8}$/, '')
    .replace(/\./g, '-')
  const spec = modelSpecs[name]
  if (!spec) return clean === ids[name]?.replace(/\./g, '-')
  const match = spec.pattern.exec(clean)
  if (!match) return false
  const version = match[1].split('-').map(Number)
  if (spec.exact) {
    return version.length === spec.exact.length && version.every((n, i) => n === spec.exact[i])
  }
  return versionAtLeast(version, spec.min)
}

const alternatives = {
  opus: ['sonnet', 'fable', 'neon'], sonnet: ['opus', 'fable'], fable: ['opus', 'sonnet'],
  astra: ['sol', 'astra62', 'neon'], sol: ['astra', 'astra62'], astra62: ['astra', 'sol'],
  neon: ['carbon', 'hydrogen'], carbon: ['neon', 'hydrogen'], hydrogen: ['neon', 'carbon'],
}
const providers = {
  gpt: ['codex', 'copilot'], claude: ['claude', 'agy', 'copilot'], gemini: ['agy', 'copilot'],
}
export function family(name) {
  if (name === 'gemini') return name
  if (!Object.hasOwn(ids, name)) throw Error('Unknown model: ' + name)
  return ids[name].split('-')[0]
}

function excluded(author) {
  return new Set(author === 'gemini' ? Object.keys(ids).filter(n => family(n) === author) : [author])
}

export function configure(author, count = 1, models = '', primary = '') {
  const row = matrix[family(author) === 'gemini' ? 'gemini' : author === 'astra62' ? 'astra' : author]
  const overrides = models ? models.split(',') : []
  if (![1,2,3].includes(count) || overrides.length > count) throw Error('Specify 1–3 seats including overrides')
  const used = excluded(author)
  const requested = overrides.map((item, index) => {
    if (item === 'auto') return
    const name = item.replace(/^!/, '')
    if (name === 'gemini' || used.has(name) || (!index && family(name) === family(author)))
      throw Error('Require distinct reviewers and an independent primary')
    family(name)
    used.add(name)
    return name
  })
  const seats = Array.from({length: Math.min(3, count + 1)}, (_, i) => {
    const name = requested[i] || [...row, ...Object.keys(ids)].find(n =>
      !used.has(n) && (i || family(n) !== family(author)))
    used.add(name)
    return {name, strict: overrides[i]?.startsWith('!') || false, effort: i >= count ? 'high' : 'medium'}
  })
  if (primary === 'opus-or-codex') {
    if (family(author) !== 'gemini' || seats[0].name !== 'opus' || seats[0].strict)
      throw Error('Opus with Codex fallback requires a Gemini author and unpinned Opus')
  } else if (primary && !providers[family(seats[0].name)].includes(primary)) throw Error('Invalid primary route')
  return {author, count, models, seats, primary}
}

export function plan(config, round, maxRounds = DEFAULT_MAX_ROUNDS) {
  if (!Number.isInteger(maxRounds) || maxRounds < 1) throw Error('Max rounds must be a positive integer')
  if (!Number.isInteger(round) || round < 1 || round > maxRounds) throw Error('Round must be 1–' + maxRounds)
  return config.seats.slice(0, config.count + (round >= 4 ? 1 : 0))
}

export function pool(route, name) {
  return route === 'agy' ? 'agy/' + (family(name) === 'gemini' ? 'google' : 'other') : route
}

export function failure(message) {
  const status = codes => new RegExp('(HTTP(/[\\d.]+)?|status( code)?)[ :]+(' + codes + ')\\b', 'i').test(message)
  if (/unauthenticated|not logged in|authentication|invalid api key|missing scope|unauthori[sz]ed|forbidden|billing/i.test(message) || status('401|403'))
    return {kind: 'access'}
  const delay = /retry-after:\s*(\d{1,2})\s*(?:s\b|$)/im.exec(message)
  if (delay && +delay[1] <= 30) return {kind: 'transient', delay: +delay[1]}
  if (/quota|usage limit|limit reached|rate.limit|out of credits|(?<![\w-])429(?![\w-])|retry-after/i.test(message)) return {kind: 'quota'}
  if (/timed? ?out|ECONNRESET|temporar|unavailable/i.test(message) || status('50[0234]')) return {kind: 'transient'}
  return {kind: 'failed'}
}

// Reserve distinct models before each parallel wave. Persist attempts before
// launch and individual answers on arrival, including partial rounds.
export async function review(state, run, save, sleep) {
  const {config, round, unavailable} = state
  const seats = plan(config, round + 1, state.maxRounds ?? DEFAULT_MAX_ROUNDS)
  const slots = state.pending.slots
  const taken = excluded(config.author)
  for (const [i, seat] of seats.entries()) {
    const prior = state.previous?.[i]
    const slot = slots[i] ??= {attempts: [], preferred: prior?.name || seat.name, via: prior?.route}
    if (!slot.preferred) slot.preferred = prior?.name || seat.name
    if (slot.result) taken.add(slot.result.name)
  }
  for (;;) {
    const wave = []
    for (const [i, seat] of seats.entries()) {
      const slot = slots[i]
      if (slot.result || slot.attempts.length >= 3) continue
      delete slot.skippedDiff
      const special = !i && config.primary === 'opus-or-codex'
      const names = special ? [slot.preferred, 'opus', 'astra', 'sol'] : seat.strict ? [seat.name] :
        [slot.preferred, seat.name, ...alternatives[seat.name], ...matrix.gemini, ...Object.keys(ids)]
      const reserved = slots.filter((s,j) => j > i && !s.result && s.attempts.length < 3)
      let next
      for (const name of new Set(names)) {
        if (taken.has(name) || (!i && family(name) === family(config.author)) ||
            (name !== slot.preferred && reserved.some(s => s.preferred === name))) continue
        const routes = special ? [name === 'opus' ? 'claude' : 'codex'] :
          !i && config.primary ? [config.primary] : providers[family(name)]
        for (const route of new Set([slot.via, ...routes])) {
          if (!routes.includes(route) || !providers[family(name)].includes(route) ||
              unavailable.includes(route) || unavailable.includes(pool(route, name))) continue
          if (state.pending.diffError && (route === 'agy' || route === 'copilot')) {
            slot.skippedDiff = state.pending.diffError
            continue
          }
          const tried = slot.attempts.filter(a => a.name === name && a.route === route && !a.restored)
          if (tried.length && (tried.length !== 1 || tried[0].kind !== 'transient')) continue
          next = {name, route, effort: seat.effort, delay: tried[0]?.delay || 0, kind: 'interrupted'}
          break
        }
        if (next) break
      }
      if (!next) continue
      slot.attempts.push(next)
      taken.add(next.name)
      wave.push({slot, next, i})
    }
    if (!wave.length) break
    save()
    const results = await Promise.allSettled(wave.map(async ({slot, next, i}) => {
      try {
        if (next.delay) await sleep(next.delay * 1000)
        const answer = await run({...next, index: i})
        next.kind = 'reviewed'
        slot.result = {name: next.name, route: next.route, ...answer}
      } catch (error) {
        taken.delete(next.name)
        const message = String(error.message || error)
        Object.assign(next, failure(message), {reason: message.slice(-400)})
        if (i === 0 && next.route === 'claude' && config.primary === 'opus-or-codex' && next.kind === 'failed')
          next.kind = 'transient'
        if (next.kind === 'access') unavailable.push(next.route)
        if (next.kind === 'quota') unavailable.push(pool(next.route, next.name))
      }
      save()
    }))
    const failed = results.find(r => r.status === 'rejected')
    if (failed) throw failed.reason
  }
  return seats.every((seat, i) => slots[i]?.result || (i && !seat.strict))
}

export function decide(state, decision) {
  const {head, findings, progress} = decision
  if (state.phase !== 'triage' || head !== state.head ||
      !['continue','stalled','close'].includes(progress) || !Array.isArray(findings))
    throw Error('Require triage for the reviewed head with findings and progress')
  const seen = new Set()
  for (const f of findings) {
    if (typeof f.id !== 'string' || !f.id.trim() || seen.has(f.id) ||
        typeof f.evidence !== 'string' || !f.evidence.trim() ||
        !['open','resolved','rejected','repaired'].includes(f.status))
      throw Error('Each finding needs a unique id, status and evidence')
    seen.add(f.id)
  }
  if (state.open.some(f => !seen.has(f.id))) throw Error('Missing carried finding')
  const open = findings.filter(f => ['open','repaired'].includes(f.status))
  if (progress === 'close' && open.length) throw Error('Unresolved findings remain')
  state.history.at(-1).decision = decision
  state.open = open
  const maxRounds = state.maxRounds ?? DEFAULT_MAX_ROUNDS
  state.phase = progress === 'close' ? 'closed' : progress === 'stalled' ? 'stalled' :
    state.round >= maxRounds ? 'limit' : 'ready'
}
