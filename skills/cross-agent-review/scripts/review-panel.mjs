import {execFileSync} from 'node:child_process'
import {createHash, randomUUID} from 'node:crypto'
import {existsSync, readFileSync, writeFileSync, renameSync, unlinkSync} from 'node:fs'
import {join, resolve} from 'node:path'
import {parseArgs} from 'node:util'
import {setTimeout as sleep} from 'node:timers/promises'
import {pathToFileURL} from 'node:url'
import {DEFAULT_MAX_ROUNDS, configure, decide, plan, pool, review} from './panel-policy.mjs'
import {invoke} from './panel-clients.mjs'
import {publishReview, configuredFor} from './github-review.mjs'

const read = file => readFileSync(file, 'utf8').replace(/^\uFEFF/, '')
const git = (...args) => execFileSync('git', args, {encoding:'utf8'}).trim()
const hash = text => createHash('sha256').update(text).digest('hex')
const branch = () => git('symbolic-ref', '--short', 'HEAD')

function positiveInt(raw, label) {
  if (raw === undefined) return undefined
  const n = /^[1-9]\d*$/.test(raw) ? Number(raw) : NaN
  if (!Number.isSafeInteger(n) || n < 1) throw Error('Invalid ' + label)
  return n
}

function verify(ref, head, pr, mr) {
  if (branch() !== ref || git('rev-parse','HEAD') !== head || git('status','--porcelain'))
    throw Error('Require the same clean branch and committed HEAD throughout review')
  if (pr) {
    const info = JSON.parse(execFileSync('gh', ['pr','view',String(pr),'--json','headRefOid,state,baseRefName,url']))
    if (info.state !== 'OPEN' || info.headRefOid !== head)
      throw Error('Require an open PR at the local head')
    return {targetBranch:info.baseRefName, url:info.url}
  }
  if (mr) {
    const info = JSON.parse(execFileSync('glab', ['mr','view',String(mr),'--output','json']))
    if (info.state !== 'opened' || info.sha !== head)
      throw Error('Require an open MR at the local head')
    return {targetBranch:info.target_branch}
  }
  return {}
}

function resolveBase(explicitBase, targetBranch, head) {
  if (explicitBase) return git('merge-base', explicitBase, head)
  if (targetBranch) {
    const remoteRef = 'refs/remotes/origin/' + targetBranch
    try {
      git('rev-parse', '--verify', remoteRef)
    } catch {
      throw Error('Fetch origin/' + targetBranch + ' or pass --base <ref>')
    }
    return git('merge-base', remoteRef, head)
  }
  try {
    return git('merge-base', 'refs/remotes/origin/HEAD', head)
  } catch {
    throw Error('Cannot resolve base ref; fetch origin/HEAD or pass --base <ref>')
  }
}

function mergeConfig(existing, v) {
  const author = v.author ?? existing.author
  const count = v.count !== undefined ? Number(v.count) : existing.count
  let models = v.models !== undefined ? v.models : (existing.models || '')
  if (v.models === undefined && models) {
    const parts = models.split(',').map(s => s.trim()).filter(Boolean)
    if (parts.length > count) models = parts.slice(0, count).join(',')
  }
  const primary = v.primary !== undefined ? v.primary : (existing.primary || '')
  return configure(author, count, models, primary)
}

function lock(file) {
  try { writeFileSync(file, String(process.pid), {flag:'wx', mode:0o600}) }
  catch (error) {
    if (error.code !== 'EEXIST') throw error
    throw Error('Check active reviewer PID ' + read(file) + ' before removing a stale lock: ' + file)
  }
}

export async function main(args, run = invoke) {
  const [action, ...rest] = args
  const allowed = {
    plan: ['author','count','models','primary','round','max-rounds'],
    review: ['author','count','models','primary','focus','pr','mr','base','max-rounds','new-requirement'],
    record: ['file','progress'], status: [], restore: ['pool','evidence'], publish: ['file','event'],
  }
  if (!Object.hasOwn(allowed, action)) throw Error('Expected plan, review, record, publish, restore or status')
  const options = Object.fromEntries(allowed[action].map(key => [key,{type:'string'}]))
  const {values: v} = parseArgs({args:rest, options})
  const config = () => configure(v.author, Number(v.count ?? 1), v.models, v.primary)
  const maxRounds = positiveInt(v['max-rounds'], 'max-rounds')
  if (action === 'plan') return plan(config(), Number(v.round ?? 1), maxRounds ?? DEFAULT_MAX_ROUNDS)

  const ref = branch()
  const file = join(git('rev-parse','--path-format=absolute','--git-common-dir'), 'review-' + hash(ref) + '.json')
  const guard = file + '.lock'
  const snapshot = () => existsSync(file) ? JSON.parse(read(file)) : null
  // Atomic replacement makes concurrent reads safe without taking the writer lock.
  if (action === 'status') return {...(snapshot() || {phase:'new'}), locked:existsSync(guard)}
  lock(guard)
  try {
    let state = snapshot()
    if (action === 'publish') {
      if (!state?.pr || !state.head || !v.file) throw Error('Require a completed PR round and --file summary')
      const {url} = verify(ref, state.head, state.pr)
      if (state.prUrl && state.prUrl !== url) throw Error('PR repository changed')
      const repo = configuredFor(url, state.pr)
      return await publishReview(state, repo, v.event, read(v.file))
    }
    function save() {
      const tmp = file + '.' + randomUUID()
      writeFileSync(tmp, JSON.stringify(state), {flag:'wx', mode:0o600})
      renameSync(tmp, file)
    }
    if (action === 'restore') {
      if (!state) throw Error('No review on this branch')
      if (!v.pool) throw Error('Require --pool <name|all>')
      const targets = v.pool === 'all' ? [...state.unavailable] : [v.pool]
      if (!targets.length || targets.some(p => !state.unavailable.includes(p)))
        throw Error('Require a disabled pool to restore')
      const evidence = v.evidence?.trim() || 'user-restored'
      state.unavailable = state.unavailable.filter(p => !targets.includes(p))
      for (const slot of state.pending?.slots || []) {
        for (const a of slot.attempts) {
          if (a.kind === 'access' && targets.includes(a.route) ||
              a.kind === 'quota' && targets.includes(pool(a.route,a.name)))
            a.restored = evidence
        }
      }
      save()
      return {unavailable:state.unavailable, round:state.round}
    }
    if (action === 'record') {
      if (!state) throw Error('No review on this branch')
      let decision
      if (v.file) {
        decision = JSON.parse(read(v.file))
      } else if (v.progress) {
        decision = {head: state.head, progress: v.progress, findings: state.open || []}
      } else {
        throw Error('Require --file or --progress')
      }
      decide(state, decision)
      save()
      return {round:state.round, phase:state.phase, open:state.open}
    }

    const head = git('rev-parse','HEAD')
    if (v.pr !== undefined && v.mr !== undefined) throw Error('Pass either --pr or --mr, not both')
    const pr = v.pr === undefined ? state?.pr : positiveInt(v.pr, 'PR number')
    const mr = v.mr === undefined ? state?.mr : positiveInt(v.mr, 'MR number')
    if (pr && mr) throw Error('Cannot mix --pr and --mr on the same branch')
    if (state?.pr && state.pr !== pr) throw Error('PR changed on this branch')
    if (state?.mr && state.mr !== mr) throw Error('MR changed on this branch')
    const {targetBranch,url} = verify(ref, head, pr, mr)
    if (state?.prUrl && state.prUrl !== url) throw Error('PR repository changed')
    const focus = read(v.focus).trim()
    if (!focus) throw Error('Empty focus file')
    const scope = v['new-requirement']?.trim()
    if (v['new-requirement'] !== undefined && (!scope || !state || state.scopes.includes(scope) ||
        state.phase === 'triage' || state.head === head)) throw Error('Require a new user requirement, new head and completed triage')
    const existed = Boolean(state)
    if (!state || scope) {
      state = {
        ref, pr, mr, baseRef: v.base || state?.baseRef,
        scopes:[...(state?.scopes || []), scope || 'initial'], round:0,
        maxRounds: maxRounds ?? DEFAULT_MAX_ROUNDS,
        phase:'ready', head:state?.head, open:state?.open || [], history:state?.history || [],
        config: v.author ? config() : state?.config || config(), unavailable:[],
      }
    }
    let autoAdvanced = false
    if (state.phase === 'triage') {
      if (head === state.head) {
        throw Error('Automatic review stopped: triage (commit repairs or run record)')
      }
      const limit = maxRounds ?? state.maxRounds ?? DEFAULT_MAX_ROUNDS
      if (state.round >= limit) {
        state.phase = 'limit'
        save()
        throw Error('Automatic review stopped: limit')
      }
      if (maxRounds !== undefined) state.maxRounds = maxRounds
      const last = state.history.at(-1)
      if (last && !last.decision) {
        last.decision = {
          head: state.head, progress: 'continue', autoAdvancedTo: head,
          unrecordedTriage: true, findings: state.open || [],
        }
      }
      state.phase = 'ready'
      autoAdvanced = true
    } else if (maxRounds !== undefined && (state.phase === 'ready' || state.phase === 'limit')) {
      if (maxRounds <= state.round) throw Error('Max rounds must exceed completed rounds')
      state.maxRounds = maxRounds
      state.phase = 'ready'
    }
    if (state.phase !== 'ready') throw Error('Automatic review stopped: ' + state.phase)
    if (existed && !scope && ['author','count','models','primary'].some(k => k in v)) {
      const next = mergeConfig(state.config, v)
      if (JSON.stringify(next) !== JSON.stringify(state.config)) {
        state.config = next
        delete state.previous
        if (state.pending) {
          // Preserve charged attempt budgets while invalidating stale seat results.
          for (const slot of state.pending.slots) {
            if (slot.result) slot.attempts.at(-1).kind = 'transient'
            delete slot.result
            delete slot.preferred
            delete slot.via
          }
        }
      }
    }
    state.pr = pr
    state.prUrl = url
    state.mr = mr
    if (v.base) state.baseRef = v.base
    const useFullRange = autoAdvanced || Boolean(state.history.at(-1)?.decision?.unrecordedTriage)
    const fullRange = !state.head || useFullRange
    const base = fullRange ? resolveBase(v.base || state.baseRef, targetBranch, head) : state.head
    if (base === head) throw Error('No new committed range')
    git('merge-base','--is-ancestor',base,head)
    let defaultBase
    try { defaultBase = git('merge-base', 'refs/remotes/origin/HEAD', head) } catch { defaultBase = null }
    const customBase = Boolean(v.base || state.baseRef || !defaultBase || base !== defaultBase)
    if (state.pending && (state.pending.head !== head || state.pending.base !== base ||
        state.pending.focus !== hash(focus))) {
      // Preserve charges after invalidation, never reuse stale responses.
      for (const slot of state.pending.slots) {
        if (slot.result) slot.attempts.at(-1).kind = 'transient'
        delete slot.result
      }
    }
    state.pending = {base, head, focus:hash(focus), slots:state.pending?.slots || []}
    const focusLines = [
      'Review intent: ' + focus, 'Carried findings: ' + JSON.stringify(state.open),
    ]
    if (useFullRange) {
      focusLines.push('Prior round auto-advanced on a new commit without recorded triage; reviewing the full branch range.')
    }
    focusLines.push(fullRange || state.round === 0
      ? 'Audit both code defects and goal fit against the stated intent: check for omitted or silently deferred requirements, hardcoded examples or narrow heuristics that fail on paraphrases or unseen realistic inputs, scope cuts that leave the workflow unusable, and unintended changes to existing behavior.'
      : 'Verify that each repair fixes the underlying defect class rather than only the cited example, without introducing regressions or dropping requirements.')
    focusLines.push('Finish with ANOTHER ROUND: yes or no and explain why.')
    const context = {base, head, pr, mr, first: !state.head, fullRange, customBase, focus: focusLines.join('\n')}
    try {
      context.patch = execFileSync('git', ['diff','--no-ext-diff','--no-textconv','--no-color',base,head,'--'],
        {encoding:'utf8', maxBuffer:1024 * 1024})
      if (!context.patch.trim()) state.pending.diffError = 'Empty text patch'
    } catch (error) {
      if (error.code !== 'ENOBUFS') throw error
      state.pending.diffError = 'Patch exceeds the 1 MiB diff transport limit'
    }
    const ok = await review(state, request => run(request, context), save, sleep)
    try {
      if (verify(ref, head, pr, mr).url !== url) throw Error('PR repository changed')
    } catch (e) {
      for (const slot of state.pending.slots) {
        if (slot.result) slot.attempts.at(-1).kind = 'transient'
        delete slot.result
      }
      save()
      throw e
    }
    if (!ok) {
      save()
      throw Error('Required reviewer unavailable. ' + (state.pending.diffError || 'Inspect status for attempts and reasons.'))
    }
    const seatCount = plan(state.config, state.round + 1, state.maxRounds ?? DEFAULT_MAX_ROUNDS).length
    const slots = state.pending.slots.slice(0, seatCount)
    const report = {scope:state.scopes.at(-1), round:++state.round, base, head, slots,
      degraded:slots.some(s => !s.result)}
    state.history.push(report)
    state.previous = slots.map(s => s.result && {name:s.result.name,route:s.result.route})
    state.head = head
    state.phase = 'triage'
    delete state.pending
    save()
    return report
  } finally { unlinkSync(guard) }
}

if (import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  main(process.argv.slice(2)).then(result => console.log(JSON.stringify(result)), error => {
    console.error(error.message)
    process.exitCode = 1
  })
}
