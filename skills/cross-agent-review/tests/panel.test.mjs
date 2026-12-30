import {test} from 'node:test'
import {appClient, configuredFor, publishReview, readAppConfig} from '../scripts/github-review.mjs'
import {authorPull,validateArgs} from '../scripts/github-pr.mjs'
import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {cpSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, symlinkSync, writeFileSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {after} from 'node:test'
import {pathToFileURL} from 'node:url'

const box = realpathSync.native(mkdtempSync(join(tmpdir(), 'panel-clients-')))
after(() => rmSync(box, {recursive:true, force:true, maxRetries:3}))
const skills = join(box, 'skills')
const panel = join(skills, 'cross-agent-review/scripts')
const runtime = join(skills, 'agent-delegation/scripts')
cpSync(new URL('../scripts/', import.meta.url), panel, {recursive:true})
cpSync(new URL('../../agent-delegation/scripts/', import.meta.url), runtime, {recursive:true})
const {configure, decide, family, failure, plan, review} = await import(pathToFileURL(join(panel, 'panel-policy.mjs')))
const {ids: catalog} = await import(pathToFileURL(join(runtime, 'lib/models.mjs')))
const {delegationScript, invoke} = await import(pathToFileURL(join(panel, 'panel-clients.mjs')))

test('every delegation model gets an independent reviewer or is refused before work starts', () => {
  const refused = []
  for (const author of Object.keys(catalog)) {
    let config
    try { config = configure(author) }
    catch (error) {
      assert.equal(error.message, 'Unknown model: ' + author)
      refused.push(author)
      continue
    }
    const [primary] = plan(config, 1)
    assert.notEqual(family(primary.name), family(author), author)
  }
  // The sztafeta skill and guide name this gap. Update them when it changes.
  assert.deepEqual(refused, ['haiku'])
})

test('moving from T3 Code to the controller keeps the extra reviewer on schedule', () => {
  // Mirrors the --count and --max-rounds rule in SKILL.md for each point of the move,
  // including T3 Code failing before its first completed round.
  for (const requested of [1,2,3]) for (const earlier of [0,1,2,3,4]) {
    for (let local = 1; local <= 5 - earlier; local++) {
      const completed = earlier + local - 1
      const count = completed >= 3 && local < 4 ? Math.min(3, requested + 1) : requested
      const seats = plan(configure('astra', count), local, 5 - earlier)
      assert.equal(seats.length, plan(configure('astra', requested), completed + 1).length,
        `requested ${requested}, ${earlier} T3 rounds, controller round ${local}`)
    }
    assert.throws(() => plan(configure('astra', requested), 6 - earlier, 5 - earlier))
  }
})

test('the reviewer template uses only Git commands a read-only reviewer may run', () => {
  const stance = readFileSync(new URL('../references/reviewer-stance.md', import.meta.url), 'utf8')
  const template = /```text\r?\n([\s\S]*?)```/.exec(stance)[1]
  const allowed = new Set([...stance.matchAll(/'Bash\(git ([\w-]+) \*\)'/g)].map(m => m[1]))
  const used = [...template.matchAll(/\bgit ([a-z][\w-]*)/g)].map(m => m[1])
  assert.ok(used.includes('diff') && used.includes('show'))
  assert.deepEqual(used.filter(command => !allowed.has(command)), [])
})

test('App tokens carry the installation permissions needed for each PR operation', async () => {
  for (const [operation,grant,expected] of [
    ['draft','write','read'],['draft','read','read'],['draft',undefined,undefined],
    ['ready','write','write'],['ready','read',undefined],[undefined,'write',undefined]
  ]) {
    const request = async (token,path,data) => {
      if (path === '/repos/example/project/installation')
        return {id:9,app_slug:'builder',permissions:{contents:grant}}
      assert.equal(path,'/app/installations/9/access_tokens')
      const permissions = {pull_requests:'write'}
      if (expected) permissions.contents = expected
      assert.deepEqual(data,{repositories:['project'],permissions})
      return {token:'installation'}
    }
    await appClient({repo:'example/project',config:{slug:'builder'},operation},request,()=> 'jwt')
  }
})

test('App creates a draft on the base repository, reuses it and marks its verified head Ready', async () => {
  const repo = 'example/project'
  assert.throws(()=>validateArgs({ready:'42'}),/--repo/)
  assert.throws(()=>validateArgs({repo,ready:'42',file:'body.md'}),/--ready/)
  assert.throws(()=>validateArgs({repo,base:'main'}),/--head/)
  const input = {base:'main',head:'fork:topic',title:'Title',body:'Body',sha:'abc'}
  const bot = 'builder[bot]'
  const pull = {user:{login:bot},draft:true,state:'open',node_id:'ID',html_url:'url',
    base:{ref:'main',repo:{full_name:repo}},head:{ref:'topic',repo:{full_name:'fork/renamed'},sha:'abc'}}
  let created = false
  let operation = 'draft'
  const client = async target => ({bot,call:async (path, data) => {
    assert.equal(target.operation,operation)
    if (path === '/repos/example/project/pulls?state=open&head=fork%3Atopic&base=main')
      return created ? [pull] : []
    if (path === '/repos/example/project/pulls') {
      assert.equal(created,false)
      assert.deepEqual(data,{base:'main',head:'fork:topic',head_repo:'renamed',title:'Title',body:'Body',draft:true})
      created = true
      return pull
    }
    if (path === '/repos/example/project/pulls/42') return pull
    assert.equal(path,'/graphql')
    assert.equal(data.variables.id,'ID')
    pull.draft = false
    return {data:{markPullRequestReadyForReview:{pullRequest:{isDraft:false}}}}
  }})
  input['head-repo'] = 'fork/renamed'
  let sha = 'stale'
  const read = path => {
    if (path === repo) return {id:1}
    if (path === 'fork/renamed') return {full_name:path,source:{id:1}}
    assert.equal(path,'fork/renamed/git/ref/heads/topic')
    return {ref:'refs/heads/topic',object:{sha}}
  }
  await assert.rejects(authorPull({repo},input,client,read),/Push the local HEAD/)
  assert.equal(created,false)
  sha = 'abc'
  assert.equal((await authorPull({repo},input,client,read)).draft,true)
  assert.equal((await authorPull({repo},input,client,read)).reused,true)
  operation = 'ready'
  const ready = {ready:'42',sha:'abc'}
  await assert.rejects(authorPull({repo},{...ready,sha:'def'},client),/Unexpected author/)
  pull.user.login = 'owner'
  await assert.rejects(authorPull({repo},ready,client),/Unexpected author/)
  assert.equal(pull.draft,true)
  pull.user.login = bot
  const denied = async () => ({bot,call:async path => path === '/graphql' ? {errors:[{}]} : pull})
  await assert.rejects(authorPull({repo},ready,denied),/Contents write.*pending installation update/)
  assert.equal((await authorPull({repo},ready,client)).draft,false)
})

test('a rejected draft surfaces a missing installation permission', async () => {
  const target = {repo:'example/project'}
  const input = {base:'main',head:'topic',title:'Title',body:'Body',sha:'abc'}
  const read = () => ({ref:'refs/heads/topic',object:{sha:'abc'}})
  const client = async () => ({call:async (path,data) => {
    if (data) throw Error('GitHub 422 on ' + path)
    return []
  }})
  await assert.rejects(authorPull(target,input,client,read),/GitHub 422.*Contents read.*pending installation update/)
})

test('same-owner fork selects the right source when both repositories have the branch', async () => {
  const repo = 'example/project'
  const input = {base:'main',head:'example:topic','head-repo':'example/fork',title:'Title',body:'Body',sha:'abc'}
  const bot = 'builder[bot]'
  const from = full_name => ({head:{repo:{full_name},ref:'topic',sha:'abc'},base:{ref:'main',repo:{full_name:repo}},
    user:{login:bot},state:'open',draft:true,html_url:full_name})
  const pulls = [from(repo)]
  const client = async () => ({bot,call:async (path,data) => {
    if (!data) return pulls
    assert.equal(data.head_repo,'fork')
    pulls.push(from('example/fork'))
    return pulls.at(-1)
  }})
  const read = path => path === repo ? {id:1} : path === 'example/fork'
    ? {full_name:path,source:{id:1}} : {ref:'refs/heads/topic',object:{sha:'abc'}}
  assert.equal((await authorPull({repo},input,client,read)).url,'example/fork')
  assert.equal((await authorPull({repo},input,client,read)).reused,true)
  assert.equal(pulls.length,2)
})

test('App configuration errors omit the private path and malformed contents', () => {
  assert.throws(()=>readAppConfig(()=>{throw Error('private-path')}), e=>e.message.startsWith('Cannot read ~') && !e.message.includes('private-path'))
  assert.throws(()=>readAppConfig(()=>'malformed-key'), e=>e.message.startsWith('Invalid JSON in ~') && !e.message.includes('malformed-key'))
})

test('App publication binds the installation, token, reviewed head, event and retry', async () => {
  const config = {slug:'reviewer',repositories:['example/project']}
  const url = 'https://github.com/example/project/pull/42'
  const target = configuredFor(url,42,config)
  assert.equal(configuredFor(url,42,{repositories:['Example/Project']}).repo,'example/project')
  assert.equal(configuredFor(url,42,{repositories:['Example/*']}).repo,'example/project')
  assert.throws(()=>configuredFor(url,42,{repositories:['another/*']}),/outside/)
  assert.throws(()=>configuredFor(url,42,{}),/array/)
  assert.throws(()=>configuredFor(url,42,{repositories:'example/project'}),/array/)
  assert.throws(()=>configuredFor(url,43,config))
  assert.throws(()=>configuredFor(url.replace('example','other'),42,config))
  const state = {head:'abc',pr:42,phase:'triage',open:[],
    history:[{round:1,head:'abc',base:'def',slots:[{result:{name:'opus'}}]}]}
  let sha = 'abc'
  let author = 'owner'
  const reviews = []
  const request = async (token,path,data) => {
    if (path === '/repos/example/project/installation') {
      assert.equal(token,'jwt')
      return {id:9,app_slug:'reviewer'}
    }
    if (path === '/app/installations/9/access_tokens') {
      assert.deepEqual(data,{repositories:['project'],permissions:{pull_requests:'write'}})
      return {token:'installation'}
    }
    assert.equal(token,'installation')
    const pull = '/repos/example/project/pulls/42'
    if (path === pull) return {state:'open',head:{sha},user:{login:author}}
    if (path === pull + '/reviews?per_page=100&page=1') return reviews
    assert.equal(path,pull + '/reviews')
    assert.equal(data.commit_id,'abc')
    assert.match(data.body,/def\.\.abc\n\nsummary/)
    const result = {...data,user:{login:'reviewer[bot]'},
      state:{APPROVE:'APPROVED',COMMENT:'COMMENTED',REQUEST_CHANGES:'CHANGES_REQUESTED'}[data.event]}
    reviews.push(result)
    return result
  }
  const send = event => publishReview(state,target,event,'summary\r\nline two',request,()=> 'jwt')
  if (process.platform === 'win32') {
    const invalid = {...target,config:{...config,clientId:'example',protectedKey:'bad-key-input'}}
    await assert.rejects(publishReview(state,invalid,'COMMENT','summary',request),
      err => /decrypt protectedKey/.test(err.message) && !err.message.includes('bad-key-input'))
  }
  await assert.rejects(send('APPROVE'),/closed triage/)
  await assert.rejects(send('UNKNOWN'),/valid --event/)
  state.pending = {}
  await assert.rejects(send('COMMENT'),/completed round/)
  delete state.pending
  author = 'reviewer[bot]'
  await assert.rejects(send('REQUEST_CHANGES'),/App authored/)
  assert.equal((await send('COMMENT')).state,'COMMENTED')
  author = 'owner'
  assert.equal((await send('REQUEST_CHANGES')).state,'CHANGES_REQUESTED')
  state.phase = 'closed'
  sha = 'moved'
  await assert.rejects(send('APPROVE'),/moved/)
  sha = 'abc'
  assert.equal((await send('APPROVE')).state,'APPROVED')
  assert.ok(!reviews[2].body.includes('\r'))
  reviews[2].body = reviews[2].body.replaceAll('\n','\r\n')
  assert.equal((await send('APPROVE')).reused,true)
  author = 'reviewer[bot]'
  await assert.rejects(send('APPROVE'),/App authored/)
  assert.equal(reviews.length,3)
})

const fresh = (...args) => ({config: configure(...args), unavailable:[], round:0, pending:{slots:[]}})
const attempt = (s, run) => review(s, run, () => {}, () => {})
const ok = {verdict:'No defects'}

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
  assert.deepEqual(plan(configure('astra'),6,6).map(s=>s.name),['opus','neon'])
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

test('triage carries unanswered findings, requires evidence, respects maxRounds and stops on a stall', () => {
  const issue = {id:'F1',status:'open',evidence:'same failing input'}
  const extended = {phase:'triage',head:'a',round:5,maxRounds:6,history:[{}],open:[issue]}
  decide(extended,{head:'a',progress:'continue',findings:[issue]})
  assert.equal(extended.phase,'ready')
  extended.phase = 'triage'
  extended.round = 6
  decide(extended,{head:'a',progress:'continue',findings:[issue]})
  assert.equal(extended.phase,'limit')

  const stalledAtLimit = {phase:'triage',head:'a',round:5,maxRounds:5,history:[{}],open:[issue]}
  decide(stalledAtLimit,{head:'a',progress:'stalled',findings:[issue]})
  assert.equal(stalledAtLimit.phase,'stalled')

  const s = {phase:'triage',head:'a',round:4,history:[{}],open:[issue]}
  const record = {head:'a', progress:'stalled', findings:[issue]}
  for (const wrong of [{head:'b'}, {progress:'close'}, {findings:[]}, {findings:[issue,issue]},
                       {findings:[{...issue,evidence:''}]}]) assert.throws(()=>decide(s,{...record,...wrong}))
  decide(s,record)
  assert.equal(s.phase,'stalled')
  assert.throws(()=>decide(s,record))
})

const context = {base:'abc', head:'def', focus:'Original goal', patch:'+change', pr:42,
  prUrl:'https://github.com/example/project/pull/42', first:true}
const request = {index:0, name:'opus', route:'claude', effort:'medium'}
const clean = 'REVIEW OUTCOME: no findings\nANOTHER ROUND: no, covered.'
const completed = {status:'completed', effectiveAccess:'read-only', text:clean}

test('every reviewer gets its explicit access, exact range, adversarial brief and session title', async () => {
  for (const [route, name] of [['claude','opus'], ['codex','astra'], ['agy','neon'], ['copilot','sol']]) {
    const isolated = ['agy','copilot'].includes(route)
    for (const fullChange of [false,true]) {
      let call
      const result = await invoke({...request, name, route}, {...context, fullChange}, options => {
        call = options
        return {...completed, effectiveAccess:options.access}
      })
      assert.deepEqual(result, {observed:null, verdict:clean})
      assert.equal(call.transport, route)
      assert.equal(call.model, name)
      assert.equal(call.clientName, 'cross-agent-review')
      assert.equal(call.title, fullChange ? 'review-pr-42' : 'review-pr-42-range')
      assert.equal(call.access, isolated ? 'diff-only' : 'read-only')
      assert.equal(call.patch, isolated ? context.patch : undefined)
      assert.equal(call.repositoryUrl, route === 'copilot' ? context.prUrl : undefined)
      assert.match(call.prompt, /adversarial.*abc\.\.def/)
      assert.match(call.prompt, /Original goal/)
      assert.match(call.prompt, /REVIEW OUTCOME: findings/)
      assert.match(call.prompt, /ANOTHER ROUND: yes/)
      assert.match(call.prompt, fullChange ? /hardcoded examples or narrow heuristics/ : /underlying defect class/)
      assert.equal(call.prompt.includes('git diff'), !isolated)
      if (route === 'claude') {
        for (const shell of ['Bash','PowerShell']) for (const command of ['git diff','git show','gh pr view','gh pr diff'])
          assert.ok(call.allowedTools.includes(shell + '(' + command + ' *)'))
      } else assert.equal(call.allowedTools, undefined)
    }
  }
  for (const mr of [undefined, 5]) await invoke(request, {...context, pr:undefined, mr}, options => {
    assert.equal(options.title, 'review-full')
    assert.ok(!options.allowedTools.some(tool => tool.includes('gh ')))
    return completed
  })
})

test('diff-only marker removal preserves indented examples for the outcome check', async () => {
  const {runAssignment} = await import(pathToFileURL(join(runtime, 'delegate.mjs')))
  const fake = join(box, 'fake-cli.mjs')
  cpSync(new URL('../../agent-delegation/tests/fake-cli.mjs', import.meta.url), fake)
  for (const [route, name] of [['agy', 'neon'], ['copilot', 'sol']]) {
    const receive = text => invoke({...request, route, name}, context, options => runAssignment(options, {
      env: {PATH: process.env.PATH, [`AGENT_DELEGATION_${route.toUpperCase()}_BIN`]: fake, FAKE: JSON.stringify({text})},
    }))
    assert.equal((await receive(clean)).verdict, clean)
    await assert.rejects(receive('    ' + clean), /review outcome/)
  }
})

test('a patch confirmation line neither creates nor consumes a section break', async () => {
  const {diffOnlyInput, withoutMarker} = await import(pathToFileURL(join(runtime, 'lib/access.mjs')))
  const {marker} = diffOnlyInput('Review', context.patch)
  const header = 'REVIEW OUTCOME: no findings'
  const conflict = 'REVIEW OUTCOME: findings'
  const receive = text => invoke(request, context, () => ({...completed, text: withoutMarker(text, marker)}))
  for (const eol of ['\n', '\r\n']) {
    const line = marker + eol
    const start = header + eol
    await assert.rejects(receive(start + line + conflict), /review outcome/)
    await assert.rejects(receive(start + '  ' + line + line + conflict), /review outcome/)
    await assert.rejects(receive(start + marker + ' ' + line + conflict), /review outcome/)
    assert.equal((await receive(header + ' ' + marker)).verdict, header)
    for (const wrap of ['*', '**', '***', '_', '__']) {
      const emphasized = wrap + marker + wrap + eol
      assert.equal((await receive(emphasized + header)).verdict, header)
      await assert.rejects(receive(start + emphasized + conflict), /review outcome/)
    }
    assert.equal((await receive(start + '**Received** ' + marker)).verdict, start + '**Received**')
    await assert.rejects(receive(line + '    ' + header), /review outcome/)
    for (const separator of [line + eol, eol + line]) {
      assert.equal((await receive(start + separator + conflict)).verdict, start + eol + conflict)
    }
    assert.equal((await receive(line + start + '    ' + conflict)).verdict, start + '    ' + conflict)
  }
})

test('a title or rule may precede the outcome with a blank separator within six nonblank lines', async () => {
  const receive = text => invoke(request, context, () => ({...completed, text}))
  const header = 'REVIEW OUTCOME: findings'
  const conflict = 'REVIEW OUTCOME: no findings'
  for (const eol of ['\n', '\r\n']) {
    const gap = eol + eol
    for (const title of ['# Code review', '---', '* * *', 'Summary' + eol + '===', 'Summary' + eol + '--']) {
      const text = title + gap + header
      assert.equal((await receive(text)).verdict, text)
      await assert.rejects(receive(text + eol + conflict), /review outcome/)
    }
    const intro = ['# Review', '', '---', ' \t', 'Part', 'Two', '===', ''].join(eol) + eol
    assert.equal((await receive(intro + header)).verdict, intro + header)
    await assert.rejects(receive('# Title' + gap + intro + header), /review outcome/)
    for (const prose of ['Checked.', 'Checked.' + eol + '# Title', 'Checked.' + eol + '***', '# Title' + gap + 'Checked.']) {
      await assert.rejects(receive(prose + gap + header), /review outcome/)
    }
    const body = '## ' + header + gap + conflict
    assert.equal((await receive(body)).verdict, body)
  }
})

test('only the complete text of a Setext title can declare an outcome', async () => {
  const receive = text => invoke(request, context, () => ({...completed, text}))
  const example = 'REVIEW OUTCOME: no findings'
  const actual = 'REVIEW OUTCOME: findings'
  for (const underline of ['===', '--', '---']) {
    for (const title of ['Expected fixture output:\n' + example, example + '\nExample only']) {
      const preamble = '# Review\n\n' + title + '\n' + underline + '\n\n'
      await assert.rejects(receive(preamble), /review outcome/)
      await assert.rejects(receive(preamble + 'REVIEW OUTCOME: unable to review'), /review outcome/)
      await assert.rejects(receive(preamble + actual + '\n' + example), /review outcome/)
      assert.equal((await receive(preamble + actual)).verdict, preamble + actual)
      await assert.rejects(receive('# A\n# B\n' + preamble + actual), /review outcome/)
    }
    for (const title of [actual, 'REVIEW OUTCOME:\n**findings**']) {
      const text = title + '\n' + underline + '\n\nDetails'
      assert.equal((await receive(text)).verdict, text)
    }
  }
})

test('a Setext underline counts toward the header and leaves adjacent declarations visible', async () => {
  const receive = text => invoke(request, context, () => ({...completed, text}))
  const header = '<strong>REVIEW OUTCOME: no findings</strong>'
  const conflict = 'REVIEW OUTCOME: unable to review'
  for (const underline of ['===', '--', '---']) {
    const title = header + '\n' + underline + '\n'
    await assert.rejects(receive(title + conflict), /review outcome/)
    await assert.rejects(receive(title + '## ' + conflict), /review outcome/)
    const sixth = '# Review\n'.repeat(4) + title
    assert.equal((await receive(sixth)).verdict, sixth)
    await assert.rejects(receive('# Title\n' + sixth), /review outcome/)
    for (const gap of ['\n', '## Examples\n', 'Examples\n---\n']) {
      const body = title + gap + conflict
      assert.equal((await receive(body)).verdict, body)
    }
  }
  await assert.rejects(receive('REVIEW OUTCOME: findings\nTwo defects remain.\n---'), /review outcome/)
})

test('wrapped declarations retain physical line numbers and stay inside their paragraph', async () => {
  const receive = text => invoke(request, context, () => ({...completed, text}))
  const header = 'REVIEW OUTCOME: no findings'
  for (const wrapped of ['REVIEW OUTCOME:\n**findings**', 'REVIEW OUTCOME:\\\nfindings', 'REVIEW\nOUTCOME: unable\nto review',
    'REVIEW OUTCOME:\n    findings', 'REVIEW\n    OUTCOME: unable\n\tto review',
    'REVIEW OUTCOME:<br>unable to\nreview', '<strong>REVIEW OUTCOME:</strong>\r\n<em>findings</em>']) {
    await assert.rejects(receive(header + '\n' + wrapped), /review outcome/)
    const body = header + '\n\n' + wrapped
    assert.equal((await receive(body)).verdict, body)
  }
  const sixth = 'Intro\n'.repeat(4) + 'REVIEW OUTCOME:\n    **findings**'
  assert.equal((await receive(sixth)).verdict, sixth)
  await assert.rejects(receive('Intro\n' + sixth), /review outcome/)
  await assert.rejects(receive(sixth + '\nREVIEW OUTCOME: no\nfindings'), /review outcome/)
  await assert.rejects(receive('REVIEW OUTCOME:\n\nfindings'), /review outcome/)
  for (const prefix of ['REVIEW', 'REVIEW OUTCOME:', 'REVIEW OUTCOME: no', 'REVIEW OUTCOME: unable\n    to']) {
    const example = header + '\n' + prefix + '\n    console.log("fixture")\nREVIEW OUTCOME: findings'
    assert.equal((await receive(example)).verdict, example)
  }
})

test('literal markup in code spans cannot create a declaration or a conflict', async () => {
  const receive = text => invoke(request, context, () => ({...completed, text}))
  const header = 'REVIEW OUTCOME: no findings'
  for (const example of ['Example: `<br>' + header + '`', 'Example: ``a ` <BR />' + header + '``',
    '`<strong>' + header + '</strong>`', 'Example: `<br>\n' + header + '\nend`', 'Example: \\<br>' + header]) {
    await assert.rejects(receive(example + '\n\nREVIEW OUTCOME: unable to review'), /review outcome/)
    const text = 'REVIEW OUTCOME: findings\n' + example
    assert.equal((await receive(text)).verdict, text)
  }
  await assert.rejects(receive(header + '\nExample: `<br>`<br>REVIEW OUTCOME: findings'), /review outcome/)
})

test('multiline literals stay intact across indented lines and leave later conflicts visible', async () => {
  const receive = text => invoke(request, context, () => ({...completed, text}))
  const header = 'REVIEW OUTCOME: no findings'
  const conflict = 'REVIEW OUTCOME: findings'
  for (const example of ['Example: `payload\n' + conflict + '\n    continued literal`',
    'Example: ``payload `\n' + conflict + '\n---\nend``',
    'Example:\n`\n' + conflict + '\n`',
    'Example:\n<code>\n' + conflict + '\n</code>',
    'Example: <code>\n' + conflict + '\n</code>',
    'Example: <CODE\r\n    title="a > b"><br>\r\n' + conflict + '\r\n    </CODE>']) {
    await assert.rejects(receive(example), /review outcome/)
    await assert.rejects(receive(example + '\n\nREVIEW OUTCOME: unable to review'), /review outcome/)
    const text = header + '\n' + example
    assert.equal((await receive(text)).verdict, text)
    await assert.rejects(receive(text + '\n' + conflict), /review outcome/)
    await assert.rejects(receive(text + '<br>' + conflict), /review outcome/)
  }
})

test('a later block cannot close an unmatched delimiter and hide a conflict', async () => {
  const receive = text => invoke(request, context, () => ({...completed, text}))
  const header = 'REVIEW OUTCOME: no findings'
  const conflict = 'REVIEW OUTCOME: findings'
  for (const [open, close] of [['`', '`'], ['<code>', '</code>']]) {
    const example = 'Example: ' + open + 'payload\n' + conflict + '\n \t\nend' + close
    await assert.rejects(receive(example), /review outcome/)
    await assert.rejects(receive(header + '\n' + example), /review outcome/)
    const mention = 'Check the ' + open + ' delimiter.\n'
    const note = 'See ' + open + 'notes' + close
    const completed = conflict + '<br>' + mention + '\n' + note
    assert.equal((await receive(completed)).verdict, completed)
    await assert.rejects(receive(header + '\n' + mention + '===\n' + conflict + '\n' + note), /review outcome/)
    const heading = mention + '## ' + header + '\n' + note
    assert.equal((await receive(heading)).verdict, heading)
    for (const boundary of ['', '## Title', '- Item', '> Quote', '```text', '<pre>', '* * *']) {
      await assert.rejects(receive(header + '\n' + mention + conflict + '\n' + boundary + '\n' + note), /review outcome/)
      const body = header + '\n' + mention + boundary + '\n' + note + '\n' + conflict
      assert.equal((await receive(body)).verdict, body)
    }
    await assert.rejects(receive(mention + '- ' + note + '\n  ' + header), /review outcome/)
  }
})

test('whole multiline code examples differ from formatting within a declaration', async () => {
  const receive = text => invoke(request, context, () => ({...completed, text}))
  const header = 'REVIEW OUTCOME: no findings'
  const conflict = 'REVIEW OUTCOME: findings'
  for (const [open, close] of [['`', '`'], ['<code>', '</code>']]) {
    for (const content of ['\n' + conflict, conflict + '\n', '\n' + conflict + '\n']) {
      const example = 'Example:\n' + open + content + close
      await assert.rejects(receive(example), /review outcome/)
      assert.equal((await receive(header + '\n' + example)).verdict, header + '\n' + example)
    }
    for (const content of [conflict, 'REVIEW\nOUTCOME: findings', 'REVIEW OUTCOME:\nfindings']) {
      const formatted = open + content + close
      assert.equal((await receive(formatted)).verdict, formatted)
      await assert.rejects(receive(header + '\n' + formatted), /review outcome/)
    }
    const sixth = '# Intro\n'.repeat(3) + open + 'REVIEW OUTCOME: no\nfindings' + close + '\n==='
    assert.equal((await receive(sixth)).verdict, sixth)
    await assert.rejects(receive('# Intro\n' + sixth), /review outcome/)
    for (const value of ['no\nfindings', '\nfindings\n']) {
      const formatted = 'REVIEW OUTCOME: ' + open + value + close
      assert.equal((await receive(formatted)).verdict, formatted)
    }
    await assert.rejects(receive(header + '\nREVIEW OUTCOME: ' + open + '\nunable to review\n' + close), /review outcome/)
  }
  for (const formatted of ['<code><strong>' + conflict + '</strong></code>',
    'REVIEW OUTCOME: <code><em title="show </code> here">findings</em></code>',
    'REVIEW OUTCOME: <code><em title="a\n# Heading">findings</em></code>',
    'REVIEW OUTCOME: <code><em title="a > b"><strong>findings</strong></em></code>']) {
    assert.equal((await receive(formatted + '\n---')).verdict, formatted + '\n---')
    await assert.rejects(receive(header + '\n' + formatted), /review outcome/)
    await assert.rejects(receive('## ' + header + '\n' + formatted + '\n---'), /review outcome/)
  }
})

test('embedded multiline tags keep adjacent declarations in the same paragraph', async () => {
  const receive = text => invoke(request, context, () => ({...completed, text}))
  const header = 'REVIEW OUTCOME: no findings'
  for (const wrapped of ['Summary <span\n    title="example">done</span>\nREVIEW OUTCOME: findings',
    'REVIEW OUTCOME: <strong\n    class="status">unable to review</strong>',
    'Summary <span\ntitle="a > b">done</span><br\n    />REVIEW OUTCOME: findings',
    'REVIEW <em\n    title="`token`">OUTCOME:</em> <strong\n    >findings</strong>']) {
    await assert.rejects(receive(header + '\n' + wrapped), /review outcome/)
    const body = header + '\n\n' + wrapped
    assert.equal((await receive(body)).verdict, body)
  }
})

test('multiline tags count nonblank source lines including any Setext underline', async () => {
  const receive = text => invoke(request, context, () => ({...completed, text}))
  for (const gap of ['\n\n', '\r\n \t\r\n\r\n']) {
    const header = '<strong title="a' + gap + 'b">REVIEW OUTCOME: no findings</strong>'
    for (const [prefix, ending] of [[4, ''], [3, '\n==='], [3, '\n---']]) {
      const sixth = '# Intro\n'.repeat(prefix) + header + ending
      assert.equal((await receive(sixth)).verdict, sixth)
      await assert.rejects(receive('# Intro\n' + sixth), /review outcome/)
      await assert.rejects(receive(sixth + '\nREVIEW OUTCOME: findings'), /review outcome/)
    }
  }
})

test('a multiline HTML opener separates body examples from the header', async () => {
  const receive = text => invoke(request, context, () => ({...completed, text}))
  const header = 'REVIEW OUTCOME: no findings'
  for (const tag of ['<pre\nclass="fixture">', '<DIV class="a > b"\r\n data-id="fixture">', '<details\n open\n>',
    '<svg\nviewBox="0 0 10 10">', '<code title="a\nb">']) {
    const example = tag + '\n' + header + '\n</' + tag.match(/^<(\w+)/)[1] + '>'
    await assert.rejects(receive(example + '\n\nREVIEW OUTCOME: unable to review'), /review outcome/)
    const text = '## REVIEW OUTCOME: findings\n' + example
    assert.equal((await receive(text)).verdict, text)
  }
  for (const open of ['<strong\n class="test">', '<strong\n    class="test">', '<strong class="test"\n>']) {
    const formatted = open + 'REVIEW OUTCOME: findings</strong>'
    await assert.rejects(receive(header + '\n' + formatted), /review outcome/)
    const sixth = 'Intro\n'.repeat(4) + formatted
    assert.equal((await receive(sixth)).verdict, sixth)
    await assert.rejects(receive('Intro\n' + sixth), /review outcome/)
  }
})

test('inline formatting and line breaks preserve visible conflicts in the opening block', async () => {
  const receive = text => invoke(request, context, () => ({...completed, text}))
  const header = 'REVIEW OUTCOME: no findings'
  const conflict = 'REVIEW OUTCOME: unable to review'
  for (const line of ['<strong>' + conflict + '</strong>', '<i><b>' + conflict + '</b></i><br>',
    'REVIEW <em class="note">OUTCOME</em>: **unable to review**', conflict + '<BR />',
    '<span data-note="a > b">' + conflict + '</span>', 'Details<br/>' + conflict]) {
    await assert.rejects(receive('# Review\n\n' + header + '\n' + line), /review outcome/)
    const body = header + '\n\n' + line
    assert.equal((await receive(body)).verdict, body)
  }
  await assert.rejects(receive(header + '<br>' + conflict), /review outcome/)
  const text = '<strong>' + header + '</strong><br/>'
  assert.equal((await receive(text)).verdict, text)
})

test('standalone HTML tags start a block only outside an open paragraph', async () => {
  const receive = text => invoke(request, context, () => ({...completed, text}))
  const header = 'REVIEW OUTCOME: no findings'
  const conflict = 'REVIEW OUTCOME: findings'
  for (const tag of ['<svg>', '<code>', '  <span title="a > b">', '<my-element/>', '</span>', '<br>',
    '<x custom-attr checked data-id = test aria:x=\'X\' />']) {
    await assert.rejects(receive(tag + '\n' + header), /review outcome/)
    await assert.rejects(receive('# Title\n' + tag + '\n' + header), /review outcome/)
    await assert.rejects(receive(header + '\n' + tag + '\n' + conflict), /review outcome/)
    const body = '## ' + header + '\n' + tag + '\n' + conflict
    assert.equal((await receive(body)).verdict, body)
  }
  await assert.rejects(receive('Summary\n===\n\n<code>\n' + header + '\n</code>\n\nREVIEW OUTCOME: unable to review'), /review outcome/)
  for (const line of ['<strong>Summary</strong>', '<a href="x">Link</a>', '<https://example.org>',
    '<x + y>', '<x = y>', '<x attr=>', '<x a="b"c="d">', '</x attr>', '<x_bad>', '<div + y>']) {
    const text = line + '\n' + header
    assert.equal((await receive(text)).verdict, text)
    await assert.rejects(receive('## ' + header + '\n' + line + '\n' + conflict), /review outcome/)
  }
})

test('only the opening prose block can declare a review outcome or contradict it', async () => {
  const receive = text => invoke(request, context, () => ({...completed, text}))
  const header = 'REVIEW OUTCOME: findings'
  const conflict = '**REVIEW OUTCOME: no findings**'
  const preambles = ['# Code review', '   ###### Details', 'Examples\n===', 'Examples\n--', '---', '- - -', '***', '* * *', '_ _ _']
  for (const boundary of [...preambles, '', ' \t', '```text', '  ~~~markdown', '- Example', '-', '*', '  1) Example', '> Quote',
    '    example', ' \texample', '    ---', '<!--', '  <pre>', '<details open>', '</div>', '<hr/>', '<![CDATA[', '| Example |', '[example]: /reference']) {
    const body = [boundary, conflict, 'REVIEW OUTCOME: unable to review'].join('\r\n')
    // Directly below a paragraph, --- is a Setext underline. Below an ATX heading it is a rule.
    const text = (boundary === '---' ? '## ' : '') + header + (boundary.includes('\n') ? '\r\n\r\n' : '\r\n') + body
    assert.equal((await receive(text)).verdict, text)
    if (boundary === '---') await assert.rejects(receive(header + '\r\n' + body), /review outcome/)
    const opening = ['Example', boundary, conflict].join('\r\n')
    if (preambles.includes(boundary)) assert.equal((await receive(opening)).verdict, opening)
    else await assert.rejects(receive(opening), /review outcome/)
  }
  const titled = '# Code review\n' + header + '\nA defect'
  assert.equal((await receive(titled)).verdict, titled)
  await assert.rejects(receive('# Code review\n' + header + '\n' + conflict), /review outcome/)
  for (const line of ['# Title\n', '---\n']) {
    assert.equal((await receive(line.repeat(5) + header)).verdict, line.repeat(5) + header)
    await assert.rejects(receive(line.repeat(6) + header), /review outcome/)
  }
  await assert.rejects(receive('<!--\n' + header + '\n-->'), /review outcome/)
  await assert.rejects(receive(header + '\n## ' + conflict), /review outcome/)
  const heading = '## ' + header + ' ##\n## Examples\n' + conflict
  assert.equal((await receive(heading)).verdict, heading)
  for (const prose of ['Checked.', 'Example with ```inline code```.', '<strong>Findings follow</strong>', '<br>', '<a href="x">Link</a>', 'Details\n'.repeat(7) + 'Conclusion']) {
    await assert.rejects(receive([header, prose, conflict].join('\n')), /review outcome/)
  }
  const sixth = '\n' + 'Intro\n'.repeat(5) + header
  assert.equal((await receive(sixth)).verdict, sixth)
  await assert.rejects(receive('Intro\n'.repeat(6) + header), /review outcome/)
})

test('receipts preserve model checks, incomplete outcomes, advisory votes and bounded retry delays', async () => {
  const receive = fields => invoke(request, context, () => ({...completed, ...fields}))
  await assert.rejects(receive({observedModel:'claude-sonnet-5-5'}), /Unexpected reviewer model/)
  await assert.rejects(receive({effectiveAccess:'auto'}), /Unexpected reviewer access/)
  for (const text of [
    '', 'No comment', 'REVIEW OUTCOME: unable to review\nANOTHER ROUND: yes', '**REVIEW OUTCOME: unable to review**',
    'I could not access the repository. Options:\nREVIEW OUTCOME: findings\nREVIEW OUTCOME: no findings\nREVIEW OUTCOME: unable to review',
    'Line 1\nLine 2\nLine 3\nLine 4\nLine 5\nREVIEW OUTCOME: findings\nREVIEW OUTCOME: unable to review',
    '```text\nREVIEW OUTCOME: findings\n```\nNo actual outcome',
    '~~~~markdown\n```text\nREVIEW OUTCOME: no findings\n```\n~~~~\nNo actual outcome',
    '~~~~text\n\t~~~~\nREVIEW OUTCOME: no findings\n~~~~',
    '- ~~~text\n  REVIEW OUTCOME: no findings\n  ~~~\n\nREVIEW OUTCOME: unable to review',
    ' \tREVIEW OUTCOME: no findings',
    '````markdown\n```text\nREVIEW OUTCOME: no findings\n```\n````\nNo actual outcome',
    '    REVIEW OUTCOME: no findings\nNo actual outcome',
    '> REVIEW OUTCOME: no findings\nNo actual outcome',
  ])
    await assert.rejects(receive({text}), /review outcome/)
  for (const text of [
    'REVIEW OUTCOME: findings\nA defect',
    '**REVIEW OUTCOME: findings**\nA defect\n**ANOTHER ROUND: yes**',
    '## REVIEW OUTCOME: no findings\nChecked.\n`ANOTHER ROUND: no`',
    'Completed read-only review.\n**REVIEW OUTCOME: findings**\nA defect\nANOTHER ROUND: yes',
    'REVIEW OUTCOME: no findings\n- ```text\n  example\nREVIEW OUTCOME: findings',
    'REVIEW OUTCOME: no findings\n- Example\n  ```text\n  example\n\nREVIEW OUTCOME: unable to review',
    'REVIEW OUTCOME: findings\n- ```text\n  REVIEW OUTCOME: no findings\n  ```\nANOTHER ROUND: yes',
    'REVIEW OUTCOME: findings\n- Example\n    ```text\n  REVIEW OUTCOME: no findings\n    ```\nANOTHER ROUND: yes',
  ]) assert.equal((await receive({text})).verdict, text)
  const state = fresh('astra', 1, '!opus', 'claude')
  const waits = []
  let calls = 0
  assert.equal(await review(state, () => ++calls === 1
    ? receive({status:'failed', failureKind:'transient', error:'busy', retryAfterSeconds:7})
    : receive({observedModel:'claude-opus-5-6'}), () => {}, ms => waits.push(ms)), true)
  assert.deepEqual(waits,[7000])
  assert.equal(state.pending.slots[0].result.observed,'claude-opus-5-6')
})

test('the installed runtime prefers its sibling and excludes checkout paths and links into them', () => {
  const home = join(box, 'home')
  const checkout = join(home, 'checkout')
  const outside = join(home, 'checkout-tools')
  const place = dir => {
    const folder = join(dir, 'skills/agent-delegation/scripts')
    mkdirSync(folder, {recursive:true})
    writeFileSync(join(folder, 'delegate.mjs'), 'throw Error("decoy")')
    return join(folder, 'delegate.mjs')
  }
  place(checkout)
  const link = join(box, 'link')
  symlinkSync(checkout, link, 'junction')
  const env = {CLAUDE_CONFIG_DIR:checkout, CODEX_HOME:link, COPILOT_HOME:outside}
  const find = () => delegationScript(checkout, env, home, join(checkout,'skills'))
  assert.throws(find, /outside the reviewed checkout/)
  const installed = place(outside)
  assert.equal(find(), installed)
  assert.equal(delegationScript(checkout, env, home), join(runtime,'delegate.mjs'))
  symlinkSync(checkout, join(outside,'skills/agent-delegation/scripts/lib'), 'junction')
  assert.throws(find, /outside the reviewed checkout/)
  const plugin = place(join(home,'.gemini/config/plugins/agent-customizations'))
  assert.equal(find(), plugin)
})

test('with an empty PATH all four routes call the installed sibling module', () => {
  const isolated = join(box,'injected')
  const target = join(isolated,'skills/cross-agent-review/scripts')
  const fake = join(isolated,'skills/agent-delegation/scripts')
  cpSync(panel, target, {recursive:true})
  mkdirSync(fake, {recursive:true})
  writeFileSync(join(fake,'delegate.mjs'), [
    'export * from ' + JSON.stringify(pathToFileURL(join(runtime,'delegate.mjs')).href),
    'export function runAssignment({transport, access}) {',
    '  console.log(transport + " " + access)',
    '  return {status:"completed", effectiveAccess:access, text:' + JSON.stringify(clean) + '}',
    '}',
  ].join('\n'))
  const file = join(isolated,'run.mjs')
  writeFileSync(file, [
    "import {invoke} from './skills/cross-agent-review/scripts/panel-clients.mjs'",
    "for (const route of ['claude','codex','agy','copilot'])",
    '  await invoke({...' + JSON.stringify(request) + ', route},' + JSON.stringify(context) + ')',
  ].join('\n'))
  const env = Object.fromEntries(Object.entries(process.env).filter(([key]) => !/^path$/i.test(key)))
  const out = execFileSync(process.execPath,[file],{env:{...env, PATH:isolated}, encoding:'utf8', windowsHide:true})
  assert.deepEqual(out.trim().split(/\r?\n/),['claude read-only','codex read-only','agy diff-only','copilot diff-only'])
})
