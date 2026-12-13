// Exercise the installed entrypoints against real Git history without starting paid clients.
import {execFileSync} from 'node:child_process'
import {mkdirSync, writeFileSync} from 'node:fs'
import {join, resolve} from 'node:path'
import {pathToFileURL} from 'node:url'
import assert from 'node:assert/strict'

const root = resolve(process.argv[2])
const box = join(root,'review-fixture')
mkdirSync(box)
const intent = join(box,'intent.md')
const decision = join(box,'decision.json')
writeFileSync(intent,'Review the committed change')
const controllers = []
for (const home of ['codex','claude','copilot','antigravity/plugins/agent-customizations']) {
  const script = join(root,home,'skills/cross-agent-review/scripts/review-panel.mjs')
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
    if (round>1) assert.match(context.focus,/missing boundary check/)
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

const head = commit('new requirement')
await assert.rejects(main(review,unused), /limit/)
const restart = [...review,'--new-requirement','extra validation']
const reset = await main(restart, (req,ctx) => {
  assert.equal(ctx.first,false)
  assert.equal(ctx.base,previous)
  assert.match(ctx.focus,/missing boundary check/)
  return {verdict:'Resolved'}
})
assert.equal(reset.round,1)
assert.equal(reset.slots.length,1)
writeFileSync(decision,JSON.stringify({head,progress:'close',findings:[{...issue,status:'resolved'}]}))
assert.equal((await main(record)).phase,'closed')
assert.equal((await main(['status'])).history.length,6)
commit('follow-up')
await assert.rejects(main(restart,unused), /new user requirement/)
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
await assert.rejects(main(['restore','--pool','codex']),/evidence/)
await main(['restore','--pool','codex','--evidence','verified quota refresh'])
assert.equal((await main(failed,()=>({verdict:'reviewed'}))).round,1)
git('switch','-qc','oversize')
writeFileSync('large.txt','X'.repeat(1024 * 1024))
git('add','large.txt')
git('commit','-qm','large')
await assert.rejects(main([...first,'--models','!neon'],unused),/1 MiB/)
assert.equal((await main(['status'])).pending.slots[0].attempts.length,0)
console.log('Installed panel on all four targets: OK')
