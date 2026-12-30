import {extractDiagnostic, jsonLines} from '../lib/errors.mjs'
import {family, formatRouteModel} from '../lib/models.mjs'
import {runProcess} from '../lib/process.mjs'

// Plan mode alone still lets write_file change the workspace, and the sandbox covers
// only terminal commands. These deny rules apply to this session and win over every
// saved allow rule. They also let the agent answer after a refused call.
const denied = ['write_file(*)', 'edit_file(*)', 'command(*)', 'mcp(*)']

export function buildArgs({model, effort, access, resume}) {
  const deny = access === 'diff-only' ? [...denied, 'read_file(*)'] : denied
  // Auto mode approves searches, commands and edits after its own safety check.
  const mode = access === 'auto' ? ['--mode', 'auto'] :
    ['--mode', 'plan', '--sandbox', '--settings', JSON.stringify({permissions: {deny}})]
  return ['--no-server', ...mode, '--output-format', 'stream-json',
    '--model', formatRouteModel('agy', model, effort), ...(resume ? ['--conversation', resume] : []),
    '--input-format', 'stream-json', '--print=']
}

// An exhausted group would otherwise fail only after the turn has started.
async function checkQuota(model, cli, options) {
  const usage = await runProcess(cli, ['usage', '--json'], options)
  if (usage.code !== 0) throw Error(extractDiagnostic('agy', usage))
  const groups = jsonLines(usage.stdout)[0]?.command?.data?.groups ?? []
  const group = groups.find(g => /^Gemini/.test(g.name) === (family(model) === 'gemini'))
  const spent = group?.buckets?.find(b => !b.disabled && b.remaining_fraction === 0)
  if (spent) throw Error('Antigravity group quota exhausted' + (spent.reset_time ? ' until ' + spent.reset_time : ''))
}

export async function run(request, receipt, {cli, env, log}) {
  const options = {cwd: request.cwd, env}
  await checkQuota(request.model, cli, options)
  const {code, stdout, stderr} = await runProcess(cli, buildArgs(request), {
    ...options, input: JSON.stringify({event: 'user', message: {content: request.prompt}}) + '\n',
    onLine(line, stream) {
      if (stream === 'stderr') return log(line)
      const event = jsonLines(line)[0]
      const id = event?.conversation_id || event?.init?.conversation_id || event?.result?.conversation_id
      if (id && id !== receipt.sessionId) {
        receipt.sessionId = id
        log('Antigravity conversation: ' + id)
      }
    },
  })
  const events = jsonLines(stdout)
  receipt.observedModel = events.find(e => e.event === 'init')?.init?.model ?? null
  const end = events.findLast(e => e.event === 'result')?.result
  if (code !== 0 || end?.status !== 'SUCCESS') throw Error(extractDiagnostic('agy', {code, stdout, stderr}))
  return end.response
}
