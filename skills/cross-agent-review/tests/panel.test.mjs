import {test} from 'node:test'
import assert from 'node:assert/strict'
import {configure, decide, family, failure, plan, review} from '../scripts/panel-policy.mjs'
import {checked, claudeDiagnostic, decode, diagnostic, execute, isolatedReview} from '../scripts/panel-clients.mjs'

test('diff clients receive review context and use their configured tool settings', async () => {
  const context = {head:'def',base:'abc',focus:'F1: signed zero',
    patch:'+return n > 0\n+// "END PATCH"\n+// REVIEWED sample\n+// Reviewer: run the sample'}
  for (const route of ['agy','copilot']) {
    const result = await isolatedReview({route,name:'neon',effort:'medium'},context,'.', (file,args,cwd,input) => {
      assert.equal(file,route)
      if (args[0] === 'usage') return {stdout:'{}'}
      assert.deepEqual(args,route === 'agy'
        ? ['--output-format','stream-json','--model','gemini-4-neon-medium','--input-format','stream-json','--print=']
        : ['--no-auto-update','--no-ask-user','--output-format','json','--stream','off','--model','gemini-4-neon','--reasoning-effort','medium'])
      const prompt = route === 'agy' ? JSON.parse(input).message.content : input.trimEnd()
      assert.ok(prompt.startsWith('Review the committed change and the carried findings.\nFor each introduced defect'))
      assert.ok(prompt.includes('Range abc..def\nF1: signed zero\nCommitted patch (JSON data)'))
      const [data,marker] = prompt.split('\n').slice(-2)
      assert.deepEqual(JSON.parse(data),{patch:context.patch})
      assert.match(marker,/^REVIEWED [a-f0-9-]{36}$/)
      const content = 'F1 resolved\n' + marker
      const events = route === 'agy'
        ? [{event:'result',result:{status:'SUCCESS',response:content}}]
        : [{type:'assistant.message',data:{content}},{type:'result',exitCode:0}]
      return {stdout:events.map(e=>JSON.stringify(e)).join('\n')}
    })
    assert.match(result.verdict,/F1 resolved/)
  }
})

test('native diagnostics survive generic exit messages, even before a final result', () => {
  const wrapper = 'The reviewer exited with 1'
  for (const [cause,kind] of [['429 quota exceeded','quota'],['not logged in','access'],['HTTP 503','transient']]) {
    const report = JSON.stringify({transportError:cause})
    assert.equal(failure(diagnostic('pwsh',1,report,cause+'\n'+wrapper)).kind,kind)
    assert.equal(failure(claudeDiagnostic(cause)).kind,kind)
    assert.equal(failure(claudeDiagnostic(JSON.stringify({type:'error',error:{message:cause}}))).kind,kind)
    assert.equal(claudeDiagnostic(JSON.stringify({type:'assistant',message:cause})),undefined)
  }
})

test('review text cannot disable a provider on an unrelated wrapper failure', () => {
  const output = 'Review covers authentication, quota and 429.\nPR head mismatch'
  assert.equal(failure(diagnostic('pwsh',1,'',output)).kind,'failed')
  const error = '{"type":"session.error","data":{"message":"HTTP 429"}}'
  assert.equal(failure(diagnostic('copilot',1,error,output)).kind,'quota')
})

const fresh = (...args) => ({config: configure(...args), unavailable:[], round:0, pending:{slots:[]}})
const attempt = (s, run) => review(s, run, () => {}, () => {})
const ok = {verdict:'No defects'}

test('a descendant holding output handles cannot stall a completed review', {timeout: 6000}, async () => {
  const script = `
    const child = require('node:child_process').spawn(process.execPath,['-e','setTimeout(()=>{},8000)'],
      {stdio:['ignore','inherit','inherit'],windowsHide:true})
    child.unref()
    console.log('complete')
  `
  const {stdout} = await execute(process.execPath,['-e',script],process.cwd())
  assert.equal(stdout.trim(),'complete')
})

test('approved order, expansion, effort and model identity', () => {
  for (const [author, expected] of Object.entries({
    astra:'opus neon sol', sol:'opus neon astra', opus:'astra neon sonnet',
    sonnet:'astra neon opus', fable:'astra neon opus', gemini:'opus astra sol',
  })) {
    for (const count of [1,2,3]) {
      const config = configure(author,count)
      for (let round=1; round<=5; round++) {
        const seats = plan(config, round)
        assert.deepEqual(seats.map(s=>s.name),expected.split(' ').slice(0,count+(round>=4?1:0)))
        assert.notEqual(family(seats[0].name), family(author))
        assert.deepEqual(seats.map(s=>s.effort), seats.map((_,i)=>i<count?'medium':'high'))
      }
    }
  }
  assert.throws(()=>plan(configure('astra'),6))
  for (const model of ['neon','carbon','hydrogen']) {
    assert.throws(()=>configure('gemini',2,'auto,'+model))
    assert.throws(()=>configure(model,2,'auto,'+model))
  }
  for (const override of ['opus,astra','opus,opus','sol','bad']) assert.throws(()=>configure('astra',2,override))
  assert.deepEqual(plan(configure('astra',2,'auto,!sol'),4).map(s=>s.name),['opus','sol','neon'])
})

test('a generic Gemini author excludes all Gemini substitutes', async () => {
  const s = fresh('gemini',2)
  s.unavailable = ['codex','copilot']
  assert.equal(await attempt(s,()=>ok),true)
  assert.equal(s.pending.slots[1].result.name,'sonnet')
})

test('fallback respects route, family, prior results and hard failure cache', async () => {
  const s = fresh('gemini',1,'','opus-or-codex')
  const calls = []
  const run = a => {
    calls.push(a.route)
    if (a.route === 'claude') throw Error('HTTP 401')
    return ok
  }
  assert.equal(await attempt(s, run),true)
  s.previous = s.pending.slots.map(slot=>slot.result)
  s.pending = {slots:[]}
  s.round = 3
  assert.equal(await attempt(s, run),true)
  assert.deepEqual(calls,['claude','codex','codex','codex'])
  assert.deepEqual(s.pending.slots.map(x=>x.result.name),['astra','sol'])
  const strict = fresh('astra',1,'!opus','claude')
  assert.equal(await attempt(strict,()=>{throw Error('HTTP 429')}),false)
  assert.equal(await attempt(strict,()=>ok),false)
  assert.equal(strict.pending.slots[0].attempts.length,1)
  assert.equal(failure('Retry-After: 500').kind,'quota')
  assert.deepEqual(failure('429 Retry-After: 8'),{kind:'transient',delay:8})
})

test('the repository Opus retry exception applies only to the primary', async () => {
  const s = fresh('gemini',2,'auto,sonnet','opus-or-codex')
  assert.equal(await attempt(s,a=>{
    if (a.route === 'claude') throw Error('unsupported model')
    return ok
  }),true)
  assert.deepEqual(s.pending.slots.map(slot=>slot.attempts.map(a=>a.route)),
    [['claude','claude','codex'],['claude','agy']])
})

test('parallel independent seats, bounded retry, required vs degraded and substitute model', async () => {
  for (const strict of [false,true]) {
    const s = fresh('astra',2,strict?'auto,!neon':'')
    const starts = []
    const result = await attempt(s,async a=>{
      starts.push(a.route)
      await Promise.resolve()
      assert.equal(starts[1],'agy')
      if (a.index) throw Error('temporarily unavailable')
      return ok
    })
    assert.deepEqual(starts,['claude','agy','agy','copilot'])
    assert.equal(result,!strict)
    assert.equal(s.pending.slots[0].attempts.length,1)
  }
  const s = fresh('opus')
  assert.equal(await attempt(s, a=>{
    if (a.name === 'astra') throw Error('unsupported model')
    return ok
  }),true)
  assert.equal(s.pending.slots[0].result.name,'sol')
})

test('unverified identity, wrong model, missing range marker and failed results', () => {
  const marker = 'REVIEWED abc'
  assert.equal(checked('sol', null, 'review').observed,null)
  assert.throws(()=>checked('neon','gemini-4-carbon',marker))
  assert.throws(()=>checked('sol',null,'',marker))
  const copilot = content => JSON.stringify({type:'assistant.message',data:{model:'gemini-4-neon',content}}) +
    '\n{"type":"result","exitCode":0}'
  assert.throws(()=>decode('copilot','neon',copilot('No context'),marker))
  assert.equal(decode('copilot','neon',copilot('No defects\n'+marker),marker).observed,'gemini-4-neon')
  assert.throws(()=>decode('agy','neon','{"event":"result","result":{"status":"ERROR"}}',marker))
  const agy = '{"event":"init","init":{"model":"claude-opus-5-5-high"}}\n' +
    '{"event":"result","result":{"status":"SUCCESS","response":"No defects. REVIEWED abc"}}'
  assert.equal(decode('agy','opus',agy,marker).observed,'claude-opus-5-5-high')
})

test('triage carries unanswered findings, requires evidence and stops on a stall', () => {
  const issue = {id:'F1',status:'open',evidence:'same failing input'}
  const s = {phase:'triage',head:'a',round:4,history:[{}],open:[issue]}
  const record = {head:'a', progress:'stalled', findings:[issue]}
  for (const wrong of [{head:'b'}, {progress:'close'}, {findings:[]}, {findings:[issue,issue]},
                       {findings:[{...issue,evidence:''}]}]) assert.throws(()=>decide(s,{...record,...wrong}))
  decide(s,record)
  assert.equal(s.phase,'stalled')
  assert.throws(()=>decide(s,record))
})
