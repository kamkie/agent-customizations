// `codex app-server` saves non-ephemeral threads with source "vscode", so Codex
// Desktop lists them under the repository. `codex exec` threads stay hidden.
import {createInterface} from 'node:readline'
import {extractDiagnostic} from '../lib/errors.mjs'
import {formatRouteModel} from '../lib/models.mjs'
import {startProcess, stopProcess} from '../lib/process.mjs'

const sandboxes = {'read-only': ['read-only', 'readOnly'], write: ['workspace-write', 'workspaceWrite']}

export const buildArgs = () => ['app-server']

// The thread settings behind an access profile. The configured sandbox sends none.
export const threadPolicy = access => ({sandbox: sandboxes[access]?.[0], approvalPolicy: 'never'})

const shorten = (value, max = 110) => {
  const text = String(value ?? '').replace(/\s+/g, ' ').trim()
  return text.length <= max ? text : text.slice(0, max - 3) + '...'
}

class AppServer {
  #nextId = 1
  #pending = new Map()
  #stderr = ''
  #closing = false
  onNotification = () => {}

  constructor(child) {
    this.child = child
    this.exited = new Promise(resolve => {
      const finish = error => {
        this.failure ??= error
        for (const {reject} of this.#pending.values()) reject(this.failure)
        this.#pending.clear()
        this.onExit?.(this.failure)
        resolve()
      }
      child.on('error', finish)
      // `close` follows the last output, so an answer sent just before exit is read first.
      child.on('close', (code, signal) => finish(Error(this.#closing ? 'codex app-server closed' :
        `codex app-server exited unexpectedly (${signal ? 'signal ' + signal : 'code ' + code})\n${this.#stderr.trim()}`)))
    })
    child.stderr.on('data', chunk => { this.#stderr += chunk })
    createInterface({input: child.stdout}).on('line', line => this.#receive(line))
  }

  #send(message) { this.child.stdin.write(JSON.stringify(message) + '\n') }

  notify(method, params) { this.#send({method, params}) }

  request(method, params) {
    if (this.failure) return Promise.reject(this.failure)
    const id = this.#nextId++
    return new Promise((resolve, reject) => {
      this.#pending.set(id, {resolve, reject})
      this.#send({id, method, params})
    })
  }

  #receive(line) {
    let message
    try { message = JSON.parse(line) } catch { return }
    if (message?.method && message.id !== undefined) {
      // Nobody can answer an approval or question here. Refuse instead of hanging.
      this.#send({id: message.id, error: {code: -32601, message: 'Unsupported request in a delegated run: ' + message.method}})
    } else if (message?.method) {
      this.onNotification(message.method, message.params ?? {})
    } else if (this.#pending.has(message?.id)) {
      const {resolve, reject} = this.#pending.get(message.id)
      this.#pending.delete(message.id)
      if (message.error) reject(Object.assign(Error(message.error.message || 'Codex request failed'), {rpcData: message.error.data}))
      else resolve(message.result ?? {})
    }
  }

  async close() {
    this.#closing = true
    this.child.stdin.end()
    const timer = setTimeout(() => stopProcess(this.child), 3000)
    await this.exited
    clearTimeout(timer)
  }
}

async function runTurn(server, threadId, params, receipt, log, redact) {
  const errors = []
  const finalAnswers = []
  let lastMessage = '', reportsPhase = false, turnId = null, queue = []
  let finish, fail
  const done = new Promise((resolve, reject) => { finish = resolve; fail = reject })
  done.catch(() => {})
  const handle = (method, event) => {
    const eventThread = event.threadId ?? event.thread?.id
    const eventTurn = event.turnId ?? event.turn?.id
    // A resumed thread can still deliver messages from an earlier turn.
    if ((eventThread && eventThread !== threadId) || (eventTurn && turnId && eventTurn !== turnId)) return
    const {item} = event
    if (method === 'item/started' && item?.type === 'commandExecution') log('Running: ' + shorten(redact(item.command ?? '')))
    else if (method === 'item/completed' && item?.type === 'agentMessage' && typeof item.text === 'string') {
      lastMessage = item.text
      if (item.phase) reportsPhase = true
      if (item.phase === 'final_answer') finalAnswers.push(item.text)
    } else if (method === 'model/rerouted') receipt.observedModel = event.toModel ?? receipt.observedModel
    else if (method === 'error') {
      if (!event.willRetry) errors.push(event.error ?? event)
      log(`Codex error${event.willRetry ? ' (retrying)' : ''}: ${shorten(redact(event.error?.message ?? ''))}`)
    } else if (method === 'turn/completed') finish(event.turn ?? {status: 'completed'})
  }
  // Notifications can arrive before the response that names the turn.
  server.onNotification = (method, event) => { queue ? queue.push([method, event]) : handle(method, event) }
  server.onExit = fail
  try {
    const {turn} = await server.request('turn/start', {threadId, ...params})
    turnId = turn?.id ?? null
    const early = queue
    queue = null
    for (const [method, event] of early) handle(method, event)
    if (turn?.status && turn.status !== 'inProgress') finish(turn)
    const end = await done
    if (end.status !== 'completed') {
      if (end.error) errors.unshift(end.error)
      throw Error(errors.length ? '' : `Codex turn ${end.status ?? 'ended without a status'}`)
    }
  } catch (error) {
    // The server can report the cause before it exits or ends the turn.
    throw Error(extractDiagnostic('codex', {errors: [error, ...errors]}))
  }
  // A Stop hook can add a closing message after the answer, so keep every final
  // answer. Older servers report no phase; use their last message.
  return finalAnswers.join('\n\n') || (reportsPhase ? '' : lastMessage)
}

export async function run(request, receipt, {cli, env, log, redact = value => value}) {
  const model = formatRouteModel('codex', request.model)
  const server = new AppServer(startProcess(cli, buildArgs(), {cwd: request.cwd, env}))
  try {
    await server.request('initialize', {
      clientInfo: {name: request.clientName, title: 'Agent Delegation', version: '1'},
      capabilities: {experimentalApi: false, optOutNotificationMethods: ['item/agentMessage/delta',
        'item/reasoning/summaryTextDelta', 'item/reasoning/summaryPartAdded', 'item/reasoning/textDelta']},
    })
    server.notify('initialized', {})
    const settings = {cwd: request.cwd, model, ...threadPolicy(request.effectiveAccess)}
    const opened = request.resume
      ? await server.request('thread/resume', {threadId: request.resume, ...settings})
      : await server.request('thread/start', {...settings, serviceName: 'agent_delegation', ephemeral: false})
    const threadId = opened.thread.id
    receipt.sessionId = threadId
    receipt.observedModel = opened.model ?? null
    // Resuming an active thread can ignore the requested sandbox, so every profile
    // requires affirmative sandbox confirmation before starting a turn.
    const expected = sandboxes[request.effectiveAccess]?.[1]
    const observedSandbox = opened.sandbox?.type ?? null
    if (expected) {
      if (observedSandbox !== expected)
        throw Error(`Codex opened the thread with ${observedSandbox ?? 'unreported'} access instead of ${request.access}`)
    } else {
      if (!['workspaceWrite', 'dangerFullAccess'].includes(observedSandbox)) {
        const hint = request.access === 'auto' ? ' or pass --access read-only' : ''
        throw Error(`Codex configured sandbox is ${observedSandbox ?? 'unreported'}, which cannot satisfy ${request.access} access; configure a writable sandbox${hint}`)
      }
      log('Sandbox from the Codex config: ' + observedSandbox)
    }
    if (request.title) {
      await server.request('thread/name/set', {threadId, name: request.title})
        .catch(error => log('Could not set the thread title: ' + error.message))
    }
    log(`Thread ready: ${threadId} (listed in Codex Desktop)`)
    return await runTurn(server, threadId, {
      input: [{type: 'text', text: request.prompt, text_elements: []}], model, effort: request.effort,
    }, receipt, log, redact)
  } catch (error) {
    throw Error(extractDiagnostic('codex', {errors: [error]}))
  } finally {
    await server.close()
  }
}
