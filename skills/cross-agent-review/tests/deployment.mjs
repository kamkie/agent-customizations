// Exercise the installed entrypoints against real Git history without starting paid clients.
import {execFileSync} from 'node:child_process'
import {copyFileSync, cpSync, mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync} from 'node:fs'
import {join, resolve} from 'node:path'
import {pathToFileURL} from 'node:url'
import assert from 'node:assert/strict'

import {tmpdir} from 'node:os'
import {after} from 'node:test'

// CI supplies the actual four installations. Standalone node --test uses disposable copies.
const original = process.cwd()
const root = process.argv[2] ? resolve(process.argv[2]) : realpathSync.native(mkdtempSync(join(tmpdir(), 'panel-install-')))
after(() => {
  process.chdir(original)
  if (!process.argv[2]) rmSync(root, {recursive:true, force:true, maxRetries:3})
})
const box = join(root,'review-fixture')
mkdirSync(box)
const intent = join(box,'intent.md')
const decision = join(box,'decision.json')
writeFileSync(intent,'Review the committed change')
const controllers = []
const scripts = []
for (const home of ['codex','claude','copilot','antigravity/plugins/agent-customizations']) {
  if (!process.argv[2]) for (const skill of ['agent-delegation','cross-agent-review'])
    cpSync(new URL('../../' + skill + '/scripts/', import.meta.url), join(root,home,'skills',skill,'scripts'), {recursive:true})
  const script = join(root,home,'skills/cross-agent-review/scripts/review-panel.mjs')
  scripts.push(script)
  const {delegationScript} = await import(new URL('./panel-clients.mjs', pathToFileURL(script)))
  assert.equal(delegationScript(box), realpathSync.native(join(root,home,'skills/agent-delegation/scripts/delegate.mjs')))
  const seats = JSON.parse(execFileSync(process.execPath,[script,'plan','--author','astra','--round','4']))
  assert.deepEqual(seats.map(s=>s.name),['opus','neon'])
  controllers.push((await import(pathToFileURL(script))).main)
}

const repo = join(box,'repo')
mkdirSync(repo)
process.chdir(repo)
const git = (...args) => execFileSync('git',args,{encoding:'utf8'}).trim()
git('init','-q','-b','main')
git('config','user.email','test@example.invalid')
git('config','user.name','Panel Test')
git('config','commit.gpgsign','false')
function commit(text) {
  writeFileSync('fixture.txt',text)
  git('add','fixture.txt')
  git('commit','-qm',text)
  return git('rev-parse','HEAD')
}
let previous = commit('base')
git('update-ref','refs/remotes/origin/main',previous)
git('symbolic-ref','refs/remotes/origin/HEAD','refs/remotes/origin/main')
git('switch','-qc','feature')
const review = ['review','--focus',intent]
const record = ['record','--file',decision]
const first = [...review,'--author','opus']
const [main] = controllers
const unused = () => assert.fail('Unexpected reviewer')
const issue = {id:'F1', status:'open', evidence:'missing boundary check'}
for (let round=1; round<=5; round++) {
  const run = controllers[(round-1)%4]
  const head = commit('repair ' + round)
  const result = await run(round === 1 ? first : review, async (request, context)=>{
    assert.equal(context.head,head)
    assert.equal(context.base,previous)
    assert.equal(context.fullChange,round === 1)
    if (round === 1) assert.match(context.focus,/goal fit.*hardcoded examples or narrow heuristics/)
    if (round>1) {
      assert.match(context.focus,/missing boundary check/)
      assert.match(context.focus,/underlying defect class/)
    }
    const snapshot = await main(['status'])
    assert.equal(snapshot.locked,true)
    assert.equal(snapshot.pending.head,head)
    await assert.rejects(main(review,unused),/active reviewer/)
    return {verdict:'Boundary check still fails'}
  })
  assert.equal(result.round,round)
  assert.equal(result.slots.length,round>3?2:1)
  assert.equal(result.degraded,false)
  await assert.rejects(main(review,unused),/triage/)
  writeFileSync(decision,JSON.stringify({head,progress:'continue',findings:[issue]}))
  const status = await main(record)
  assert.equal(status.phase,round === 5?'limit':'ready')
  if (round<5) await assert.rejects(main(review,unused),/No new committed range/)
  previous = head
}

const head = commit('round 6 authorized')
await assert.rejects(main(review,unused), /limit/)
const round6 = await main([...review,'--max-rounds','6'], (req,ctx) => {
  assert.equal(ctx.base,previous)
  assert.equal(ctx.head,head)
  return {verdict:'Round 6 reviewed'}
})
assert.equal(round6.round,6)
assert.equal(round6.slots.length,2)
writeFileSync(decision,JSON.stringify({head,progress:'continue',findings:[issue]}))
assert.equal((await main(record)).phase,'limit')
previous = head

const nextHead = commit('new requirement')
await assert.rejects(main(review,unused), /limit/)
const restart = [...review,'--new-requirement','extra validation']
const reset = await main(restart, (req,ctx) => {
  assert.equal(ctx.first,false)
  assert.equal(ctx.fullChange,true)
  assert.equal(ctx.base,previous)
  assert.match(ctx.focus,/missing boundary check/)
  assert.match(ctx.focus,/goal fit.*hardcoded examples or narrow heuristics/)
  return {verdict:'Resolved'}
})
assert.equal(reset.round,1)
assert.equal(reset.slots.length,1)
writeFileSync(decision,JSON.stringify({head:nextHead,progress:'close',findings:[{...issue,status:'resolved'}]}))
assert.equal((await main(record)).phase,'closed')
assert.equal((await main(['status'])).history.length,7)
commit('follow-up')
await assert.rejects(main(restart,unused), /new user requirement/)

// Mid-scope panel changes, optional record auto-advance, explicit --base (stacked branch), and claude without --pr
git('switch','-qc','stacked-parent','main')
const parentHead = commit('stacked parent commit')
git('switch','-qc','stacked-child')
const childHead1 = commit('stacked child commit 1')
const stackedR1 = await main([...review,'--author','astra','--base','stacked-parent'], (req,ctx) => {
  assert.equal(ctx.base,parentHead)
  assert.equal(ctx.head,childHead1)
  assert.equal(ctx.fullChange,true)
  assert.equal(req.route,'claude')
  return {verdict:'Round 1 finding'}
})
assert.equal(stackedR1.round,1)
assert.deepEqual((await main(['status'])).unavailable,[])
// Same HEAD still requires triage or a new commit
await assert.rejects(main(review,unused),/triage/i)
// Committing a repair auto-advances without requiring record, reviews full branch range, and allows changing panel mid-scope
const childHead2 = commit('stacked child repair')
const stackedR2 = await main([...review,'--count','2','--models','auto,sol'], (req,ctx) => {
  assert.equal(ctx.base,parentHead)
  assert.equal(ctx.head,childHead2)
  assert.equal(ctx.fullChange,true)
  assert.match(ctx.focus,/full branch range/)
  assert.match(ctx.focus,/goal fit.*hardcoded examples or narrow heuristics/)
  return {verdict:'Clean'}
})
assert.equal(stackedR2.round,2)
assert.equal(stackedR2.slots.length,2)
assert.deepEqual(stackedR2.slots.map(s=>s.result.name),['opus','sol'])
// Lightweight record --progress without --file
assert.equal((await main(['record','--progress','close'])).phase,'closed')

// After a completed T3 Code round, --base <last reviewed head> keeps the controller on the repair.
// The reviewed part alone exceeds the diff transport limit, which a diff-only reviewer must not hit again.
git('switch','-qc','moved-from-t3','main')
writeFileSync('reviewed.txt','X'.repeat(1024 * 1024))
git('add','reviewed.txt')
const t3Head = commit('reviewed through T3 Code')
const t3Repair = commit('repair after the T3 round')
writeFileSync(intent,'Carried from T3 round 1: F1 missing boundary check')
const moved = await main([...review,'--author','opus','--models','!neon','--base',t3Head,'--max-rounds','4'], (req,ctx) => {
  assert.equal(ctx.base,t3Head)
  assert.equal(ctx.head,t3Repair)
  assert.doesNotMatch(ctx.patch,/reviewed\.txt/)
  assert.match(ctx.focus,/F1 missing boundary check/)
  return {verdict:'Still open'}
})
assert.equal(moved.round,1)
// A later repair without recorded triage still starts at the T3 head, not at the branch point.
const movedRepair = commit('second repair after the move')
await main(review, (req,ctx) => {
  assert.equal(ctx.base,t3Head)
  assert.equal(ctx.head,movedRepair)
  return {verdict:'Clean'}
})
assert.equal((await main(['status'])).maxRounds,4)
writeFileSync(intent,'Review the committed change')

// Mid-round panel change preserves charged attempts (cannot evade 3-attempt budget)
git('switch','-qc','budget-preserve','main')
commit('budget test')
await assert.rejects(main([...review,'--author','opus','--models','!astra','--primary','codex'], () => {
  throw Error('temporary failure')
}), /Required reviewer/)
const beforeChange = await main(['status'])
assert.equal(beforeChange.pending.slots[0].attempts.length, 2)
let secondRunCalls = 0
await assert.rejects(main([...review,'--count','2','--models','sol,neon','--primary',''], req => {
  if (req.index === 0) secondRunCalls++
  throw Error('still failing')
}), /Required reviewer/)
const afterChange = await main(['status'])
assert.equal(secondRunCalls, 1)
assert.equal(afterChange.pending.slots[0].attempts.length, 3)

git('switch','-qc','movement')
writeFileSync('fixture.txt','dirty')
await assert.rejects(main(first,unused),/clean branch/)
commit('review movement')
await assert.rejects(main(first,()=>{commit('movement');return {verdict:'stale'}}),/clean branch/)
assert.equal((await main(['status'])).round,0)
git('switch','-qc','unavailable')
const failed = [...first,'--primary','codex','--models','!astra']
await assert.rejects(main(failed,()=>{throw Error('HTTP 429')}),/Required reviewer/)
await assert.rejects(main(failed,unused),/Required reviewer/)
const state = await main(['status'])
assert.equal(state.pending.slots[0].attempts.length,1)
assert.equal(state.round,0)
// Lightweight restore works without --evidence and also supports --pool all
assert.deepEqual((await main(['restore','--pool','codex'])).unavailable,[])
assert.equal((await main(failed,()=>({verdict:'reviewed'}))).round,1)
git('switch','-qc','oversize')
writeFileSync('large.txt','X'.repeat(1024 * 1024))
git('add','large.txt')
git('commit','-qm','large')
await assert.rejects(main([...first,'--models','!neon'],unused),/1 MiB/)
assert.equal((await main(['status'])).pending.slots[0].attempts.length,0)

// Exercise the real panel-to-runtime boundary on each installed target.
const fake = join(box, 'fake-cli.mjs')
copyFileSync(new URL('../../agent-delegation/tests/fake-cli.mjs', import.meta.url), fake)
const overrides = Object.fromEntries(['CLAUDE','CODEX','AGY','COPILOT'].map(key => ['AGENT_DELEGATION_' + key + '_BIN',fake]))
for (const [i, route] of ['claude','codex','agy','copilot'].entries()) {
  git('switch','-qc','integration-' + route,'main')
  const head = commit('change for ' + route)
  const model = ['opus','astra','neon','sol'][i]
  const args = [...review, '--author', i === 0 ? 'astra' : 'opus', '--models', '!' + model, '--primary', route]
  const text = 'REVIEW OUTCOME: no findings\nANOTHER ROUND: no, covered.'
  const result = JSON.parse(execFileSync(process.execPath, [scripts[i], ...args], {windowsHide:true,
    env:{...process.env, ...overrides, CLAUDE_CONFIG_DIR:join(box,'config'), FAKE:JSON.stringify({text})}}))
  assert.equal(result.head, head)
  assert.deepEqual(result.slots[0].result, {name:model, route, observed:null, verdict:text})
}
console.log('Installed panel on all four targets: OK')
