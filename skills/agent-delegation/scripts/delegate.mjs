#!/usr/bin/env node
// Run one assignment on one locally installed agent CLI. Needs Node.js 20 or newer.
// Progress goes to stderr, one JSON receipt to stdout.
import {existsSync, mkdtempSync, readFileSync, realpathSync, rmSync, rmdirSync, statSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {basename, dirname, join, resolve} from 'node:path'
import {fileURLToPath} from 'node:url'
import {parseArgs} from 'node:util'
import {MAX_PATCH_BYTES, diffOnlyInput, requireWorktree, resolveAccess, support, withoutMarker} from './lib/access.mjs'
import {canonical, checkoutRoot, checkoutRoots, resolveCli} from './lib/discovery.mjs'
import {childEnv, createRedactor} from './lib/env.mjs'
import {classifyFailure} from './lib/errors.mjs'
import {family, formatRouteEffort, formatRouteModel, matchesModel, providers} from './lib/models.mjs'
import {interrupt, runProcess, writeOutputFile} from './lib/process.mjs'
import * as agy from './transports/agy.mjs'
import * as claude from './transports/claude.mjs'
import * as codex from './transports/codex.mjs'
import * as copilot from './transports/copilot.mjs'

export * as models from './lib/models.mjs'
export * as errors from './lib/errors.mjs'
export * as discovery from './lib/discovery.mjs'

const transports = {claude, codex, agy, copilot}
const guardedStreams = new WeakSet()
function guardStream(stream) {
  if (stream && typeof stream.on === 'function' && !guardedStreams.has(stream)) {
    guardedStreams.add(stream)
    stream.on('error', () => {})
  }
}
const stderrLog = message => {
  guardStream(process.stderr)
  process.stderr.write(`[agent-delegation] ${message}\n`, () => {})
}

// Throws for a request that must not start. Never chooses wider access or another client.
function prepare(options, starting) {
  const {model, access = 'auto', configuredSandbox = false, resume = null, allowedTools = [], repositoryUrl, clientName = 'agent-delegation'} = options
  if (!model) throw Error('Choose --model')
  const serving = providers[family(model)]
  const transport = options.transport ??
    serving.find(name => support[name].includes(access)) ?? serving[0]
  if (!Object.hasOwn(transports, transport)) throw Error('Unknown transport: ' + transport)
  const effectiveAccess = resolveAccess(transport, access, configuredSandbox)
  const effort = formatRouteEffort(transport, model, options.effort)
  formatRouteModel(transport, model, effort)
  if (!/^[a-z][a-z0-9-]*$/.test(clientName)) throw Error('Client name must be lowercase letters, digits and hyphens')
  const cwd = canonical(options.cwd ?? process.cwd())
  if (!existsSync(cwd) || !statSync(cwd).isDirectory()) throw Error('Working directory does not exist: ' + cwd)
  if (access === 'write') requireWorktree(cwd)
  if (allowedTools.length && transport !== 'claude') throw Error('--allowed-tool works only with claude')
  const {fromPr, addDirs = []} = options
  if (fromPr != null && (transport !== 'claude' || resume || !/^[1-9]\d*$/.test(fromPr)))
    throw Error('--from-pr needs a Claude PR number and cannot be combined with --resume')
  if (addDirs.length && (transport !== 'copilot' || access === 'diff-only'))
    throw Error('--add-dir works only with copilot auto or read-only access')
  if (repositoryUrl && (transport !== 'copilot' || access !== 'diff-only')) throw Error('--repository-url works only with copilot diff-only runs')
  if (resume !== null && !/^[A-Za-z0-9][\w.:-]*$/.test(resume)) throw Error('Invalid session ID: ' + resume)
  if (resume && access === 'diff-only') throw Error('A diff-only run starts a new session and cannot resume one')
  if (options.patch != null && access !== 'diff-only') throw Error('--patch-file needs diff-only access')
  const outputFile = options.outputFile ? resolve(options.outputFile) : null
  if (starting) {
    if (!options.prompt?.trim()) throw Error('Provide a prompt')
    if (access === 'diff-only' && !options.patch?.trim()) throw Error('Diff-only access needs a non-empty patch')
    if (Buffer.byteLength(options.patch ?? '') > MAX_PATCH_BYTES) throw Error('Patch exceeds the 1 MiB diff-only limit')
    // Find these out before paying for an answer.
    if (outputFile && existsSync(outputFile)) throw Error('Output file already exists: ' + outputFile)
    if (outputFile && !existsSync(dirname(outputFile))) throw Error('Output folder does not exist: ' + dirname(outputFile))
  }
  // Antigravity cannot name a conversation. A resumed session keeps its name unless a new one is given.
  const title = transport === 'agy' ? null :
    options.title?.replace(/\s+/g, ' ').trim() || (resume || fromPr ? null : 'delegate-' + basename(checkoutRoot(cwd) ?? cwd))
  return {transport, model, effort, access, effectiveAccess, title, resume, fromPr, allowedTools, addDirs: addDirs.map(canonical),
    repositoryUrl, clientName, cwd, outputFile, prompt: options.prompt, patch: options.patch}
}

// Report how an assignment would start. Throws when the request itself is invalid.
export function planAssignment(options, {env = process.env} = {}) {
  const request = prepare(options, false)
  const {transport, model, effort, access, effectiveAccess, title, cwd} = request
  const plan = {version: 1, transport, requestedModel: model, effort, access, effectiveAccess,
    title, cwd, available: false, binary: null, argv: null, error: null}
  if (transport === 'codex') plan.thread = {...codex.threadPolicy(effectiveAccess), ephemeral: false}
  const args = transports[transport].buildArgs(request)
  try {
    const cli = resolveCli(transport, {checkouts: checkoutRoots(cwd, env), env})
    Object.assign(plan, {available: true, binary: cli.binary, argv: [cli.command, ...cli.prefix, ...args]})
  } catch (error) {
    plan.error = error.message
    // Explicit offline checks still see the arguments, next to available: false.
    if (options.allowMissingBinary) plan.argv = [transport, ...args]
  }
  return plan
}

// Always resolves to a receipt. `rejected` means that no client was started.
export async function runAssignment(options, {env = process.env, log = stderrLog} = {}) {
  const redact = createRedactor(env)
  const safeLog = message => {
    try {
      const pending = log(redact(String(message)))
      if (pending && typeof pending.catch === 'function') pending.catch(() => {})
    } catch { /* best-effort logging */ }
  }
  const receipt = {version: 1, status: 'rejected', transport: options.transport ?? null, requestedModel: options.model ?? null,
    observedModel: null, effort: options.effort ?? null, requestedAccess: options.access ?? 'auto', effectiveAccess: null,
    sessionId: options.resume ?? null, title: options.title ?? null, cwd: options.cwd ?? process.cwd(), outputFile: null,
    diagnosticLog: null, text: null, failureKind: null, retryAfterSeconds: null, error: null}
  let isolated = null
  try {
    const request = prepare(options, true)
    const {transport, model, effort, access, effectiveAccess, title, cwd: checkout} = request
    Object.assign(receipt, {transport, effort, effectiveAccess, title, cwd: checkout})
    // Builds the arguments once so that a refused tool rejects the run.
    transports[transport].buildArgs(request)
    const cli = resolveCli(transport, {checkouts: checkoutRoots(checkout, env), env})
    let marker = null
    if (access === 'diff-only') {
      isolated = realpathSync.native(mkdtempSync(join(tmpdir(), 'agent-delegation-')))
      const wrapped = diffOnlyInput(request.prompt, request.patch)
      marker = wrapped.marker
      Object.assign(request, {prompt: wrapped.input, cwd: isolated})
      receipt.cwd = isolated
    }
    receipt.status = 'failed'
    safeLog(`Starting ${transport}: model ${model}, access ${effectiveAccess}`)
    const answer = await transports[transport].run(request, receipt, {
      cli, log: safeLog, redact, checkout, env: childEnv(transport, {env, access, cwd: request.cwd, clientName: request.clientName}),
    })
    if (!matchesModel(model, receipt.observedModel)) throw Error('Unexpected model: ' + receipt.observedModel)
    const rawText = marker ? withoutMarker(answer ?? '', marker) : answer
    if (typeof rawText !== 'string' || !rawText.trim()) throw Error(`${transport} finished without a final answer`)
    const text = redact(rawText)
    receipt.text = text
    if (request.outputFile) {
      writeOutputFile(request.outputFile, text)
      receipt.outputFile = request.outputFile
    }
    receipt.status = 'completed'
  } catch (error) {
    const rawError = String(error?.message || error)
    const failure = receipt.status === 'rejected' ? {kind: 'failed'} : classifyFailure(redact.forClassify(rawError))
    receipt.error = redact(rawError)
    receipt.failureKind = failure.kind
    receipt.retryAfterSeconds = failure.retryAfterSeconds ?? null
    safeLog('Failed: ' + receipt.error)
  } finally {
    if (isolated) {
      try {
        rmSync(join(isolated, '.git'), {recursive: true, force: true, maxRetries: 3})
        rmdirSync(isolated)
      } catch { safeLog('Inspect the leftover folder ' + isolated) }
    }
  }
  return receipt
}

// Local installation only: this cannot tell whether a client is signed in.
export function probeTransports({cwd = process.cwd(), env = process.env} = {}) {
  return Promise.all(Object.keys(transports).map(async transport => {
    const result = {transport, available: false, binary: null, version: null, access: support[transport], error: null}
    try {
      const cli = resolveCli(transport, {checkouts: checkoutRoots(cwd, env), env})
      result.binary = cli.binary
      const {code, stdout, stderr} = await runProcess(cli, ['--version'], {cwd: tmpdir(), env: childEnv(transport, {env}), timeout: 20_000})
      if (code !== 0) throw Error(stderr.trim() || `${transport} --version exited ${code}`)
      result.version = stdout.trim().split(/\r?\n/)[0]
      result.available = true
    } catch (error) { result.error = error.message }
    return result
  }))
}

const usage = `Usage: node delegate.mjs <run|plan|probe> [options]

  run    Run one assignment and print its receipt
  plan   Print how the assignment would start, without starting it
  probe  List the installed clients (only --cwd applies)

  --model <name>           astra, astra62, sol, opus, sonnet, fable, haiku, neon, carbon, hydrogen or an exact ID
  --access <profile>       auto (default), read-only, diff-only (agy, copilot) or write (claude, codex)
  --transport <name>       claude, codex, agy or copilot (default: first that serves the model and access)
  --effort <level>         Reasoning effort
  --prompt <text>          Assignment, or
  --prompt-file <path>     UTF-8 file with the assignment
  --patch-file <path>      Patch for diff-only access
  --cwd <dir>              Repository or worktree (default: current directory)
  --title <text>           Session name (not supported by agy)
  --client-name <name>     Origin recorded in Codex and Claude sessions (default: agent-delegation)
  --resume <id>            Continue the session from an earlier receipt
  --from-pr <n>            Resume the Claude session linked to a PR number
  --add-dir <dir>          Extra Copilot directory, repeatable (auto or read-only)
  --allowed-tool <rule>    Extra Claude tool, repeatable
  --repository-url <url>   GitHub URL that lists a copilot diff-only session
  --configured-sandbox     Codex write only: use the sandbox from the user's Codex config, as auto does
  --output-file <path>     Also write the answer to a new file
  --allow-missing-binary   plan only: exit 0 when the client is not installed
`

const readText = file => readFileSync(file, 'utf8').replace(/^\uFEFF/, '')

export async function main(args) {
  const [action, ...rest] = args
  if (!action || action === 'help' || args.includes('--help') || args.includes('-h')) return {text: usage, code: action ? 0 : 2}
  const string = {type: 'string'}, boolean = {type: 'boolean'}
  try {
    if (!['run', 'plan', 'probe'].includes(action)) throw Error('Expected run, plan or probe')
    const {values: v} = parseArgs({args: rest, options: action === 'probe' ? {cwd: string} : {
      model: string, access: string, transport: string, effort: string, prompt: string, 'prompt-file': string, 'patch-file': string,
      cwd: string, title: string, 'client-name': string, resume: string, 'allowed-tool': {type: 'string', multiple: true},
      'from-pr': string, 'add-dir': {type: 'string', multiple: true},
      'repository-url': string, 'configured-sandbox': boolean, 'output-file': string,
      ...(action === 'plan' ? {'allow-missing-binary': boolean} : {}),
    }})
    if (action === 'probe') return {value: {version: 1, transports: await probeTransports(v)}, code: 0}
    if (v.prompt !== undefined && v['prompt-file'] !== undefined) throw Error('Pass either --prompt or --prompt-file')
    const options = {
      model: v.model, access: v.access, transport: v.transport, effort: v.effort, cwd: v.cwd, title: v.title, resume: v.resume,
      prompt: v['prompt-file'] === undefined ? v.prompt : readText(v['prompt-file']),
      patch: v['patch-file'] === undefined ? undefined : readText(v['patch-file']),
      clientName: v['client-name'], allowedTools: v['allowed-tool'], repositoryUrl: v['repository-url'],
      fromPr: v['from-pr'], addDirs: v['add-dir'],
      configuredSandbox: v['configured-sandbox'], outputFile: v['output-file'], allowMissingBinary: v['allow-missing-binary'],
    }
    if (action === 'plan') {
      const plan = planAssignment(options)
      return {value: plan, code: plan.available || options.allowMissingBinary ? 0 : 1}
    }
    const receipt = await runAssignment(options)
    return {value: receipt, code: {completed: 0, failed: 1, rejected: 2}[receipt.status]}
  } catch (error) {
    return {value: {version: 1, status: 'rejected', failureKind: 'failed', error: error.message}, code: 2}
  }
}

const self = fileURLToPath(import.meta.url)
if (existsSync(process.argv[1] ?? '') && realpathSync.native(process.argv[1]) === realpathSync.native(self)) {
  // A closed or failing progress stream must never abort the receipt on stdout.
  guardStream(process.stderr)
  // Stop the client first, then still print the receipt with its session ID.
  for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, () => interrupt(signal))
  const {text, value, code} = await main(process.argv.slice(2))
  process.stdout.write(text ?? JSON.stringify(value, null, 2) + '\n', () => process.exit(code))
}
