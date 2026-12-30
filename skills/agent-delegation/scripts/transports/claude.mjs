import {randomUUID} from 'node:crypto'
import {appendFileSync, mkdirSync} from 'node:fs'
import {homedir} from 'node:os'
import {join, resolve} from 'node:path'
import {readOnlyTools} from '../lib/access.mjs'
import {envValue, redactJsonLine} from '../lib/env.mjs'
import {extractDiagnostic, jsonLines} from '../lib/errors.mjs'
import {formatRouteModel} from '../lib/models.mjs'
import {runProcess} from '../lib/process.mjs'

export function buildArgs(request, sessionId = '<generated-uuid>') {
  const {model, effort, access, title, resume, allowedTools} = request
  const args = ['-p', '--output-format', 'stream-json', '--verbose',
    ...(request.fromPr ? ['--from-pr', String(request.fromPr)] : resume ? ['--resume', resume] : ['--session-id', sessionId]),
    ...(title ? ['--name', title] : []),
    '--model', formatRouteModel('claude', model), ...(effort ? ['--effort', effort] : [])]
  if (access !== 'read-only')
    return [...args, '--permission-mode', 'auto', '--permission-prompts', 'none',
      ...(allowedTools.length ? ['--allowedTools', ...allowedTools] : [])]
  // Allow rules in user or project settings would add to these tools, and a
  // checkout's own settings can run hooks. Load neither, nor any MCP server.
  const tools = readOnlyTools(allowedTools)
  return [...args, '--permission-mode', 'dontAsk', '--restricted', '--strict-mcp-config',
    '--tools', [...new Set(tools.map(tool => tool.split('(')[0]))].join(','),
    '--disallowedTools', 'Edit', 'Write', 'NotebookEdit', 'Bash(* --output*)', 'PowerShell(* --output*)',
    '--allowedTools', ...tools]
}

export async function run(request, receipt, {cli, env, log, redact = value => value}) {
  const sessionId = request.fromPr ? null : request.resume || randomUUID()
  const configDir = resolve(request.cwd, envValue(env, 'CLAUDE_CONFIG_DIR') || join(homedir(), '.claude'))
  const logDir = join(configDir, 'logs', 'agent-delegation')
  mkdirSync(logDir, {recursive: true})
  receipt.sessionId = sessionId
  const logName = sessionId ?? `pr-${request.fromPr}-${randomUUID()}`
  receipt.diagnosticLog = join(logDir, logName.replace(/[^\w.-]/g, '-') + '.jsonl')
  if (sessionId) log(`Claude session: ${sessionId} (config ${configDir})`)
  log(`Diagnostic log: ${receipt.diagnosticLog}`)
  const {code, stdout, stderr} = await runProcess(cli, buildArgs(request, sessionId), {
    cwd: request.cwd, env, input: request.prompt,
    onLine(line, stream) {
      appendFileSync(receipt.diagnosticLog, redactJsonLine(line, redact) + '\n')
      if (stream === 'stderr') return log(line)
      const event = jsonLines(line)[0]
      if (!receipt.sessionId && event?.session_id) {
        receipt.sessionId = event.session_id
        log(`Claude session: ${receipt.sessionId} (config ${configDir})`)
      }
      const content = event?.message?.content
      for (const item of Array.isArray(content) ? content : []) if (item?.type === 'tool_use') log('Tool: ' + item.name)
    },
  })
  const events = jsonLines(stdout)
  receipt.observedModel = events.find(e => e.type === 'system' && e.subtype === 'init')?.model ?? null
  const end = events.findLast(e => e.type === 'result')
  if (!end || end.is_error || code !== 0) throw Error(extractDiagnostic('claude', {code, stdout, stderr}))
  receipt.sessionId = end.session_id || receipt.sessionId
  return end.result
}
