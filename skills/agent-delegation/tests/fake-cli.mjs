// Stands in for all four clients. The tests copy it outside the checkout.
// FAKE holds the scenario as JSON, FAKE_LOG receives one JSON line per launch.
// Only variables under test are recorded, so nothing real reaches the disk.
import {appendFileSync, existsSync, writeFileSync} from 'node:fs'
import {createInterface} from 'node:readline'

const args = process.argv.slice(2)
const fake = JSON.parse(process.env.FAKE || '{}')
const send = value => process.stdout.write(JSON.stringify(value) + '\n')
const env = Object.fromEntries(Object.entries(process.env)
  .filter(([key]) => /^(GIT_|T3_|T3CODE_|COPILOT_A|CLAUDE_CODE_ENTRYPOINT$)/i.test(key))
  .map(([key, value]) => [key, /^(T3_|T3CODE_)/i.test(key) && process.env.FAKE_RECORD_T3 !== '1' ? '<present>' : value]))
const record = extra => process.env.FAKE_LOG && appendFileSync(process.env.FAKE_LOG, JSON.stringify({
  args, cwd: process.cwd(), git: existsSync('.git'), env, ...extra}) + '\n')

async function stdin() {
  let text = ''
  for await (const chunk of process.stdin.setEncoding('utf8')) text += chunk
  return text
}

// A multi-byte character split across two writes must survive.
async function sendSplit(value) {
  const bytes = Buffer.from(JSON.stringify(value) + '\n')
  const cut = Math.max(1, bytes.indexOf(0xc5) + 1)
  process.stdout.write(bytes.subarray(0, cut))
  await new Promise(resolve => setTimeout(resolve, 30))
  process.stdout.write(bytes.subarray(cut))
}

const fail = () => { process.stderr.write(fake.stderr + '\n'); process.exit(fake.code ?? 1) }

if (args.includes('--version')) {
  console.log('fake 1.0')
} else if (args[0] === 'usage') {
  send({command: {data: {groups: [
    {name: 'Gemini Models', buckets: [{remaining_fraction: fake.gemini ?? 0.5}]},
    {name: 'Claude and GPT models', buckets: [{remaining_fraction: fake.other ?? 0.5}]},
  ]}}})
} else if (args[0] === 'app-server') {
  const calls = []
  const answer = (id, result) => send({id, result})
  createInterface({input: process.stdin}).on('line', line => {
    const {id, method, params, error} = JSON.parse(line)
    calls.push({method, params, error})
    if (method === 'initialize') answer(id, {})
    else if (method === 'thread/start' || method === 'thread/resume') {
      if (fake.rpcError) return send({id, error: fake.rpcError})
      const type = {'read-only': 'readOnly', 'workspace-write': 'workspaceWrite'}[params.sandbox] ?? 'dangerFullAccess'
      const sandbox = fake.sandbox === 'missing' ? undefined : fake.sandbox === 'null' ? null : {type: fake.sandbox ?? type}
      answer(id, {thread: {id: params.threadId ?? 'thread-1'}, model: fake.model, ...(sandbox !== undefined ? {sandbox} : {})})
    } else if (method === 'thread/name/set') answer(id, {})
    else if (method === 'thread/readState/update') {
      if (fake.readError) send({id, error: {message: fake.readError}})
      else if (!fake.ignoreRead) answer(id, {readState: {firstUnread: null, revision: 'new'}})
    }
    else if (method === 'turn/start') {
      const {threadId} = params
      if (fake.exit) fail()
      if (fake.writeOutput) writeFileSync(fake.writeOutput, 'someone else')
      // The turn's first notifications can precede the response that names it.
      send({method: 'item/started', params: {threadId, turnId: 'turn-1', item: {type: 'commandExecution', command: fake.command ?? 'git diff'}}})
      answer(id, {turn: {id: 'turn-1', status: 'inProgress'}})
      send({id: 900, method: 'item/commandExecution/requestApproval', params: {}})
      send({method: 'item/completed', params: {threadId, turnId: 'turn-0', item: {type: 'agentMessage', text: 'stale turn', phase: 'final_answer'}}})
      send({method: 'item/completed', params: {threadId, turnId: 'turn-1', item: {type: 'agentMessage', text: 'working', phase: 'commentary'}}})
      if (fake.rerouted) send({method: 'model/rerouted', params: {threadId, turnId: 'turn-1', toModel: fake.rerouted}})
      if (fake.turnError) send({method: 'error', params: {threadId, turnId: 'turn-1', error: fake.turnError}})
      else send({method: 'item/completed', params: {threadId, turnId: 'turn-1', item: {type: 'agentMessage', text: fake.text ?? '', phase: 'final_answer'}}})
      for (const change of fake.changes ?? [])
        send({method: 'thread/readState/changed', params: {threadId, ...change}})
      send({method: 'turn/completed', params: {threadId, turn: {id: 'turn-1', status: fake.turnError ? 'failed' : 'completed'}}})
    }
  }).on('close', () => { record({calls}); process.exit(0) })
} else {
  const input = fake.ignoreInput ? '' : await stdin()
  record({input})
  if (fake.stderr) fail()
  // Diff-only prompts end with the marker line.
  const marker = fake.dropMarker ? '' : /^REVIEWED [\w-]+$/m.exec(args.includes('--print=') ? JSON.parse(input).message.content : input)?.[0]
  const text = [fake.text ?? '', marker].filter(Boolean).join('\n')
  if (args.includes('--print=')) {
    send({event: 'init', conversation_id: 'conversation-1', init: {model: fake.model}})
    await sendSplit({event: 'result', result: {status: fake.error ? 'ERROR' : 'SUCCESS', error: fake.error, response: text}})
  } else if (args.includes('-p')) {
    send({type: 'system', subtype: 'init', model: fake.model, session_id: fake.sessionId})
    send({type: 'result', is_error: false, result: 'an earlier result'})
    await sendSplit({type: 'result', is_error: Boolean(fake.error), result: fake.error ?? text})
  } else {
    if (fake.error) send({type: 'session.error', data: {message: fake.error}})
    else await sendSplit({type: 'assistant.message', data: {model: fake.model, content: text}})
    send({type: 'result', exitCode: fake.error ? 1 : 0})
  }
}
