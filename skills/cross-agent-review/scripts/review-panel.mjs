import {execFileSync} from 'node:child_process'
import {createHash, randomUUID} from 'node:crypto'
import {existsSync, readFileSync, writeFileSync, renameSync, unlinkSync} from 'node:fs'
import {join, resolve} from 'node:path'
import {parseArgs} from 'node:util'
import {setTimeout as sleep} from 'node:timers/promises'
import {pathToFileURL} from 'node:url'
import {configure, decide, plan, pool, review} from './panel-policy.mjs'
import {invoke} from './panel-clients.mjs'

const read = file => readFileSync(file, 'utf8').replace(/^\uFEFF/, '')
const git = (...args) => execFileSync('git', args, {encoding:'utf8'}).trim()
const hash = text => createHash('sha256').update(text).digest('hex')
const branch = () => git('symbolic-ref', '--short', 'HEAD')

function verify(ref, head, pr) {
  if (branch() !== ref || git('rev-parse','HEAD') !== head || git('status','--porcelain'))
    throw Error('Require the same clean branch and committed HEAD throughout review')
  if (pr) {
    const info = JSON.parse(execFileSync('gh', ['pr','view',String(pr),'--json','headRefOid,state,baseRefName']))
    if (info.state !== 'OPEN' || info.headRefOid !== head || info.baseRefName !== git('symbolic-ref','--short','refs/remotes/origin/HEAD').slice(7))
      throw Error('Require an open PR at the local head targeting the fetched default branch')
  }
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
    plan: ['author','count','models','primary','round'],
    review: ['author','count','models','primary','focus','pr','new-requirement'],
    record: ['file'], status: [], restore: ['pool','evidence'],
  }
  if (!Object.hasOwn(allowed, action)) throw Error('Expected plan, review, record, restore or status')
  const options = Object.fromEntries(allowed[action].map(key => [key,{type:'string'}]))
  const {values: v} = parseArgs({args:rest, options})
  const config = () => configure(v.author, Number(v.count ?? 1), v.models, v.primary)
  if (action === 'plan') return plan(config(), Number(v.round ?? 1))

  const ref = branch()
  const file = join(git('rev-parse','--path-format=absolute','--git-common-dir'), 'review-' + hash(ref) + '.json')
  const guard = file + '.lock'
  const snapshot = () => existsSync(file) ? JSON.parse(read(file)) : null
  // Atomic replacement makes concurrent reads safe without taking the writer lock.
  if (action === 'status') return {...(snapshot() || {phase:'new'}), locked:existsSync(guard)}
  lock(guard)
  try {
    let state = snapshot()
    function save() {
      const tmp = file + '.' + randomUUID()
      writeFileSync(tmp, JSON.stringify(state), {flag:'wx', mode:0o600})
      renameSync(tmp, file)
    }
    if (action === 'restore') {
      if (!state?.unavailable.includes(v.pool) || !v.evidence?.trim() || (v.pool === 'claude' && !state.pr))
        throw Error('Require a disabled pool and independent evidence of restored access')
      state.unavailable = state.unavailable.filter(p => p !== v.pool)
      for (const slot of state.pending?.slots || []) {
        for (const a of slot.attempts) {
          if (a.kind === 'access' && a.route === v.pool || a.kind === 'quota' && pool(a.route,a.name) === v.pool)
            a.restored = v.evidence
        }
      }
      save()
      return {unavailable:state.unavailable, round:state.round}
    }
    if (action === 'record') {
      if (!state) throw Error('No review on this branch')
      decide(state, JSON.parse(read(v.file)))
      save()
      return {round:state.round, phase:state.phase, open:state.open}
    }

    const head = git('rev-parse','HEAD')
    const pr = v.pr === undefined ? state?.pr : Number(v.pr)
    if (pr !== undefined && (!Number.isSafeInteger(pr) || pr <= 0)) throw Error('Invalid PR number')
    if (state?.pr && state.pr !== pr) throw Error('PR changed on this branch')
    verify(ref, head, pr)
    const focus = read(v.focus).trim()
    if (!focus) throw Error('Empty focus file')
    const scope = v['new-requirement']?.trim()
    if (v['new-requirement'] !== undefined && (!scope || !state || state.scopes.includes(scope) ||
        state.phase === 'triage' || state.head === head)) throw Error('Require a new user requirement, new head and completed triage')
    if (!state || scope) {
      state = {
        ref, pr, scopes:[...(state?.scopes || []), scope || 'initial'], round:0,
        phase:'ready', head:state?.head, open:state?.open || [], history:state?.history || [],
        config: v.author ? config() : state?.config || config(), unavailable:pr ? [] : ['claude'],
      }
    } else if (['author','count','models','primary'].some(k => k in v)) {
      if (JSON.stringify(config()) !== JSON.stringify(state.config)) throw Error('Cannot change panel within a scope')
    }
    if (state.phase !== 'ready') throw Error('Automatic review stopped: ' + state.phase)
    if (!state.pr && pr) state.unavailable = state.unavailable.filter(p => p !== 'claude')
    state.pr = pr
    const base = state.head || git('merge-base','refs/remotes/origin/HEAD',head)
    if (base === head) throw Error('No new committed range')
    git('merge-base','--is-ancestor',base,head)
    if (state.pending && (state.pending.head !== head || state.pending.base !== base ||
        state.pending.focus !== hash(focus))) {
      // Preserve charges after invalidation, never reuse stale responses.
      for (const slot of state.pending.slots) {
        if (slot.result) slot.attempts.at(-1).kind = 'transient'
        delete slot.result
      }
    }
    state.pending = {base, head, focus:hash(focus), slots:state.pending?.slots || []}
    const context = {base, head, pr, first: !state.head, focus: [
      'Review intent: ' + focus, 'Carried findings: ' + JSON.stringify(state.open),
      'Finish with ANOTHER ROUND: yes or no and explain why.',
    ].join('\n')}
    try {
      context.patch = execFileSync('git', ['diff','--no-ext-diff','--no-textconv','--no-color',base,head,'--'],
        {encoding:'utf8', maxBuffer:1024 * 1024})
      if (!context.patch.trim()) state.pending.diffError = 'Empty text patch'
    } catch (error) {
      if (error.code !== 'ENOBUFS') throw error
      state.pending.diffError = 'Patch exceeds the 1 MiB diff transport limit'
    }
    const ok = await review(state, request => run(request, context), save, sleep)
    try { verify(ref, head, pr) } catch (e) {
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
    const {slots} = state.pending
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
