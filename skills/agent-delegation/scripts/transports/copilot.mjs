import {execFileSync} from 'node:child_process'
import {randomUUID} from 'node:crypto'
import {checkoutRoots, findGit} from '../lib/discovery.mjs'
import {withoutGit} from '../lib/env.mjs'
import {extractDiagnostic, jsonLines} from '../lib/errors.mjs'
import {formatRouteModel} from '../lib/models.mjs'
import {runProcess} from '../lib/process.mjs'

const permissions = {
  auto: ['--allow-all-tools', '--allow-all-urls'],
  'read-only': ['--available-tools', 'view', 'grep', 'glob', '--deny-tool', 'shell', 'write'],
  // An empty list leaves the model no tools at all.
  'diff-only': ['--available-tools', '--deny-tool', 'shell', 'write'],
}

export function buildArgs({model, effort, access, title, resume, addDirs = []}, sessionId = '<generated-uuid>') {
  return [...(resume ? ['--resume=' + resume] : ['--name', title, '--session-id', sessionId]),
    '--disable-builtin-mcps', '--no-custom-instructions', '--no-auto-update', '--no-ask-user',
    ...permissions[access], ...addDirs.flatMap(dir => ['--add-dir', dir]),
    '--output-format', 'json', '--stream', 'off',
    '--model', formatRouteModel('copilot', model), ...(effort ? ['--reasoning-effort', effort] : [])]
}

// Rebuild the URL from owner and name so nothing else in it, such as a token, is copied.
export function githubUrl(url) {
  const [, owner, name] = /^(?:(?:https?|ssh):\/\/(?:[^/?#]*@)?|git@)github\.com(?::\d+)?[/:]([\w.-]+)\/([\w.-]+?)(?:\.git)?(?:[/?#]|$)/i.exec(url ?? '') ?? []
  return owner && `https://github.com/${owner}/${name}.git`
}

// The Copilot app lists a session under the project whose GitHub repository the
// session recorded. An empty repository with only an origin URL records it without
// exposing the checkout's files, hooks or configuration.
export function identifyRepository(dir, {checkout, repositoryUrl, env = process.env, log = () => {}}) {
  try {
    const program = findGit({checkouts: checkoutRoots(checkout, env), env})
    const git = (cwd, ...args) => execFileSync(program, args,
      {cwd, env: withoutGit(env), encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'], windowsHide: true}).trim()
    git(dir, 'init', '--quiet', '--template=')
    // Read the configured value: `remote get-url` applies insteadOf mirrors.
    const url = githubUrl(repositoryUrl ?? git(checkout, 'config', '--get-all', 'remote.origin.url').split(/\r?\n/)[0])
    if (!url) throw Error('no GitHub repository')
    git(dir, 'remote', 'add', 'origin', url)
  } catch {
    // Command errors can quote the URL.
    log('The Copilot app will not list this session: its GitHub repository could not be recorded')
  }
}

export async function run(request, receipt, {cli, env, log, checkout}) {
  if (request.access === 'diff-only')
    identifyRepository(request.cwd, {checkout, repositoryUrl: request.repositoryUrl, env, log})
  receipt.sessionId = request.resume || randomUUID()
  log('Copilot session: ' + receipt.sessionId)
  const {code, stdout, stderr} = await runProcess(cli, buildArgs(request, receipt.sessionId), {
    cwd: request.cwd, env, input: request.prompt, onLine: (line, stream) => { if (stream === 'stderr') log(line) },
  })
  const events = jsonLines(stdout)
  const answer = events.findLast(e => e.type === 'assistant.message')?.data
  receipt.observedModel = answer?.model ?? null
  const end = events.at(-1)
  if (code !== 0 || end?.type !== 'result' || end.exitCode !== 0)
    throw Error(extractDiagnostic('copilot', {code, stdout, stderr}))
  receipt.sessionId = end.sessionId || receipt.sessionId
  return answer?.content
}
