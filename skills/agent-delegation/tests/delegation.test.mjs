import assert from 'node:assert/strict'
import {execFileSync, spawn, spawnSync} from 'node:child_process'
import {copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, symlinkSync, writeFileSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {delimiter, dirname, join} from 'node:path'
import {after, describe, test} from 'node:test'
import {fileURLToPath} from 'node:url'
import {discovery, errors, models, planAssignment, probeTransports, runAssignment} from '../scripts/delegate.mjs'
import {childEnv, createRedactor} from '../scripts/lib/env.mjs'
import {runProcess} from '../scripts/lib/process.mjs'
import {githubUrl} from '../scripts/transports/copilot.mjs'

const here = dirname(fileURLToPath(import.meta.url))
const delegate = join(here, '../scripts/delegate.mjs')
const windows = process.platform === 'win32'
const box = realpathSync.native(mkdtempSync(join(tmpdir(), 'delegation-test-')))
after(() => rmSync(box, {recursive: true, force: true, maxRetries: 5, retryDelay: 100}))

const folder = (...parts) => { const path = join(box, ...parts); mkdirSync(path, {recursive: true}); return path }
const git = (cwd, ...args) => execFileSync('git', args, {cwd, encoding: 'utf8', windowsHide: true}).trim()
const fakeCli = join(folder('bin'), 'fake-cli.mjs')
copyFileSync(join(here, 'fake-cli.mjs'), fakeCli)

const repo = folder('repo')
git(repo, 'init', '-q', '-b', 'main')
git(repo, 'remote', 'add', 'origin', 'https://user:secret@github.com/example/project.git')
git(repo, '-c', 'user.name=Test', '-c', 'user.email=test@example.invalid', '-c', 'commit.gpgsign=false', 'commit', '-qm', 'base', '--allow-empty')
const worktree = join(box, 'worktree')
git(repo, 'worktree', 'add', '-q', worktree, '-b', 'topic')

const polish = 'Zażółć gęślą jaźń 🦊'
const names = {claude: 'opus', codex: 'sol', agy: 'neon', copilot: 'haiku'}
const observed = {claude: 'claude-opus-5-6', codex: 'gpt-6.2-sol', agy: 'gemini-4-neon-medium', copilot: 'claude-haiku-5.5'}
const all = Object.keys(names)
const overrides = Object.fromEntries(all.map(name => [`AGENT_DELEGATION_${name.toUpperCase()}_BIN`, fakeCli]))
let count = 0

// Strip inherited host T3/Git/Copilot variables so ordinary tests never leak real tokens to disk.
const baseEnv = Object.fromEntries(Object.entries(process.env).filter(([key]) => !/^(T3_|T3CODE_|GIT_|COPILOT_)/i.test(key)))

// One run against the fake client. Returns the receipt, the launches it saw and the log.
async function run(transport, options = {}, fake = {}, extraEnv = {}) {
  const log = join(box, `launch-${++count}.jsonl`)
  const messages = []
  const env = {...baseEnv, ...overrides, CLAUDE_CONFIG_DIR: join(box, 'claude-config'), FAKE_LOG: log,
    FAKE: JSON.stringify({model: observed[transport], text: polish, ...fake}), ...extraEnv}
  const receipt = await runAssignment({transport, model: names[transport], cwd: repo, prompt: polish, ...options},
    {env, log: message => messages.push(message)})
  const launches = existsSync(log) ? readFileSync(log, 'utf8').trim().split('\n').map(line => JSON.parse(line)) : []
  return {receipt, launches, launch: launches.at(-1), messages}
}

const has = (args, ...sequence) => args.some((_, i) => sequence.every((value, j) => args[i + j] === value))
const plan = (options, env = {}) => planAssignment({cwd: repo, ...options}, {env: {...baseEnv, ...overrides, ...env}})

describe('agent delegation', {concurrency: 4}, () => {
  for (const transport of all) {
    test(`${transport} runs with auto access by default and keeps UTF-8 intact`, async () => {
      const outputFile = join(box, `answer-${transport}.md`)
      const {receipt, launch} = await run(transport, {outputFile, title: 'Zadanie  testowe'})
      assert.deepEqual(Object.keys(receipt), ['version', 'status', 'transport', 'requestedModel', 'observedModel', 'effort',
        'requestedAccess', 'effectiveAccess', 'sessionId', 'title', 'cwd', 'outputFile', 'diagnosticLog', 'text',
        'failureKind', 'retryAfterSeconds', 'error'])
      assert.equal(receipt.error, null)
      assert.equal(receipt.status, 'completed')
      assert.equal(receipt.text, polish)
      assert.equal(readFileSync(outputFile, 'utf8'), polish)
      assert.equal(receipt.outputFile, outputFile)
      assert.equal(receipt.observedModel, observed[transport])
      assert.equal(receipt.requestedAccess, 'auto')
      assert.equal(receipt.effectiveAccess, transport === 'codex' ? 'configured-sandbox' : 'auto')
      assert.equal(receipt.title, transport === 'agy' ? null : 'Zadanie testowe')
      assert.ok(receipt.sessionId)
      const input = {agy: () => JSON.parse(launch.input).message.content,
        codex: () => launch.calls.find(c => c.method === 'turn/start').params.input[0].text}[transport]?.() ?? launch.input
      assert.equal(input, polish)

      const again = await run(transport, {outputFile})
      assert.equal(again.receipt.status, 'rejected')
      assert.match(again.receipt.error, /already exists/)
      assert.equal(again.launches.length, 0)
      assert.equal(readFileSync(outputFile, 'utf8'), polish)
    })

    test(`${transport} inherits the T3 environment without reporting its values`, async () => {
      const t3 = {T3_ACP_MCP_AUTHORIZATION: 'secret-token', T3_ACP_MCP_CALL: 'secret-call', T3CODE_TEST: 'secret-home', FAKE_RECORD_T3: '1'}
      const profiles = [{}, {access: 'read-only'}, ...(['claude', 'codex'].includes(transport) ? [{access: 'write', cwd: worktree}] : [])]
      for (const options of profiles) {
        const {receipt, launch, messages} = await run(transport, options, {}, t3)
        assert.equal(receipt.status, 'completed')
        for (const [name, value] of Object.entries(t3)) if (name !== 'FAKE_RECORD_T3') assert.equal(launch.env[name], value)
        assert.doesNotMatch(JSON.stringify(receipt) + messages.join('\n'), /secret-/)
      }
    })

    test(`${transport} rejects an answer from another model`, async () => {
      const {receipt} = await run(transport, {outputFile: join(box, `wrong-${transport}.md`)}, {model: 'gpt-5-other'})
      assert.equal(receipt.status, 'failed')
      assert.match(receipt.error, /Unexpected model: gpt-5-other/)
      assert.equal(receipt.observedModel, 'gpt-5-other')
      assert.equal(receipt.text, null)
      assert.equal(existsSync(join(box, `wrong-${transport}.md`)), false)
    })

    test(`${transport} reports an unknown model as null and an empty answer as a failure`, async () => {
      assert.equal((await run(transport, {}, {model: undefined})).receipt.observedModel, null)
      const {receipt} = await run(transport, {}, {text: ''})
      assert.equal(receipt.status, 'failed')
      assert.match(receipt.error, /without a final answer/)
    })

    test(`${transport} resumes the named session`, async () => {
      const {receipt, launch} = await run(transport, {resume: 'session-9'})
      assert.equal(receipt.status, 'completed')
      if (transport === 'codex') {
        assert.equal(launch.calls.find(c => c.method === 'thread/resume').params.threadId, 'session-9')
        assert.equal(launch.calls.some(c => c.method === 'thread/start' || c.method === 'thread/name/set'), false)
      } else {
        const expected = {claude: ['--resume', 'session-9'], agy: ['--conversation', 'session-9'], copilot: ['--resume=session-9']}
        assert.ok(has(launch.args, ...expected[transport]))
        assert.equal(launch.args.includes('--session-id'), false)
      }
      assert.equal((await run(transport, {resume: '--evil'})).receipt.status, 'rejected')
    })
  }

  test('each profile sends the arguments that enforce it', async () => {
    const args = async (...options) => (await run(...options)).launch.args
    const claude = await args('claude')
    assert.ok(has(claude, '--permission-mode', 'auto') && has(claude, '--model', 'opus') && !claude.includes('--allowedTools'))
    assert.ok(has(await args('claude', {allowedTools: ['Bash(npm test *)']}), '--allowedTools', 'Bash(npm test *)'))
    assert.ok(has(claude, '--permission-prompts', 'none'))
    assert.ok(has(await args('claude', {access: 'write', cwd: worktree}), '--permission-mode', 'auto', '--permission-prompts', 'none'))
    const review = await args('claude', {access: 'read-only', allowedTools: ['Bash(git diff *)']})
    assert.ok(has(review, '--permission-mode', 'dontAsk', '--restricted', '--strict-mcp-config', '--tools', 'Read,Glob,Grep,Bash'))
    assert.deepEqual(review.slice(review.indexOf('--allowedTools') + 1), ['Read', 'Glob', 'Grep', 'Bash(git diff *)'])
    assert.ok(has(review, '--disallowedTools', 'Edit', 'Write', 'NotebookEdit'))
    assert.ok(!review.includes('--permission-prompts'))

    assert.ok(has(await args('agy'), '--no-server', '--mode', 'auto'))
    for (const access of ['read-only', 'diff-only']) {
      const agy = await args('agy', {access, patch: access === 'diff-only' ? 'diff' : undefined})
      assert.ok(has(agy, '--mode', 'plan', '--sandbox', '--settings'))
      assert.ok(agy.includes('--no-server'))
      const {deny} = JSON.parse(agy[agy.indexOf('--settings') + 1]).permissions
      // Plan mode alone lets write_file change the checkout.
      for (const rule of ['write_file(*)', 'edit_file(*)', 'command(*)', 'mcp(*)']) assert.ok(deny.includes(rule))
      assert.equal(deny.includes('read_file(*)'), access === 'diff-only')
    }
    assert.equal((await args('agy')).some(arg => arg.includes('dangerously')), false)

    assert.ok(has(await args('copilot'), '--allow-all-tools', '--allow-all-urls'))
    const readOnly = await args('copilot', {access: 'read-only'})
    assert.ok(has(readOnly, '--available-tools', 'view', 'grep', 'glob', '--deny-tool', 'shell', 'write'))
    assert.ok(has(await args('copilot', {access: 'diff-only', patch: 'diff'}), '--available-tools', '--deny-tool', 'shell', 'write'))
    for (const flag of ['--disable-builtin-mcps', '--no-custom-instructions', '--no-auto-update', '--no-ask-user']) assert.ok(readOnly.includes(flag))
  })

  test('Claude PR resume reports the linked session, without starting or renaming one', async () => {
    const {receipt, launch, messages} = await run('claude', {fromPr: 42}, {sessionId: 'linked'})
    assert.ok(has(launch.args, '--from-pr', '42'))
    for (const flag of ['--session-id', '--resume', '--name']) assert.ok(!launch.args.includes(flag))
    assert.equal(receipt.sessionId, 'linked')
    assert.ok(messages.some(m => m.includes('Claude session: linked')))
    assert.equal((await run('claude', {fromPr: 42}, {stderr: 'no match'})).receipt.sessionId, null)
  })

  test('Copilot adds external directories to auto and read-only sessions', async () => {
    const dirs = [folder('shared brief'), folder('evidence')]
    for (const access of ['auto', 'read-only']) {
      const {launch} = await run('copilot', {access, addDirs: dirs})
      assert.ok(has(launch.args, '--add-dir', dirs[0], '--add-dir', dirs[1]))
    }
  })

  test('codex opens a persistent thread under the sandbox of its profile', async () => {
    for (const [options, sandbox, effective] of [
      [{access: 'read-only'}, 'read-only', 'read-only'], [{access: 'write', cwd: worktree}, 'workspace-write', 'write'],
      [{}, undefined, 'configured-sandbox'], [{access: 'write', cwd: worktree, configuredSandbox: true}, undefined, 'configured-sandbox'],
    ]) {
      const {receipt, launch, messages} = await run('codex', {...options, effort: 'low', clientName: 'some-workflow'})
      const call = method => launch.calls.find(c => c.method === method)?.params
      const start = call('thread/start')
      assert.equal(start.sandbox, sandbox)
      assert.equal(start.approvalPolicy, 'never')
      assert.equal(start.ephemeral, false)
      assert.equal(start.model, 'gpt-6.2-sol')
      assert.equal(call('turn/start').effort, 'low')
      assert.equal(call('initialize').clientInfo.name, 'some-workflow')
      assert.ok(call('thread/name/set').name.startsWith('delegate-'))
      assert.equal(receipt.effectiveAccess, effective)
      assert.equal(receipt.text, polish)
      assert.ok(messages.some(m => m.startsWith('Thread ready: thread-1')) && messages.includes('Running: git diff'))
      // An approval request is refused instead of hanging the run.
      assert.equal(launch.calls.find(c => c.error)?.error.code, -32601)
    }
    const widened = await run('codex', {access: 'read-only'}, {sandbox: 'dangerFullAccess'})
    assert.match(widened.receipt.error, /dangerFullAccess access instead of read-only/)
    assert.equal(widened.launch.calls.some(c => c.method === 'turn/start'), false)
    for (const missing of ['missing', 'null']) {
      const unconfirmed = await run('codex', {access: 'read-only'}, {sandbox: missing})
      assert.equal(unconfirmed.receipt.status, 'failed')
      assert.match(unconfirmed.receipt.error, /unreported access instead of read-only/)
      assert.equal(unconfirmed.launch.calls.some(c => c.method === 'turn/start'), false)
    }
    for (const badSandbox of ['readOnly', 'missing', 'null']) {
      for (const opts of [{}, {access: 'write', cwd: worktree, configuredSandbox: true}]) {
        const res = await run('codex', opts, {sandbox: badSandbox})
        assert.equal(res.receipt.status, 'failed')
        assert.match(res.receipt.error, /configured sandbox is (readOnly|unreported)/)
        assert.equal(res.launch.calls.some(c => c.method === 'turn/start'), false)
      }
    }
    assert.match((await run('codex', {}, {rerouted: 'gpt-6.2-luna'})).receipt.error, /Unexpected model: gpt-6.2-luna/)
  })

  const unread = {readState: {firstUnread: {type: 'turn', turnId: 'turn-1'}, revision: 'seen'}}
  const updates = launch => launch.calls.filter(c => c.method === 'thread/readState/update').map(c => c.params)

  test('codex acknowledges just the delivered review or panel turn, including on resume', async () => {
    for (const options of [{clientName: 'cross-agent-review', access: 'read-only'},
      {clientName: 'convene-model-panel', resume: 'session-9'}]) {
      const {launch, receipt} = await run('codex', options, {changes: [unread]})
      assert.equal(receipt.text, polish)
      assert.equal(launch.calls[0].params.capabilities.experimentalApi, true)
      assert.deepEqual(updates(launch), [{threadId: options.resume ?? 'thread-1', operation: {type: 'read'}, expectedRevision: 'seen'}])
    }
  })

  test('codex leaves other workflows, unrelated unread positions and unsuccessful turns alone', async () => {
    const ordinary = await run('codex', {title: 'review-pr-1'}, {changes: [unread]})
    assert.equal(ordinary.launch.calls[0].params.capabilities.experimentalApi, false)
    assert.deepEqual(updates(ordinary.launch), [])
    for (const fake of [{changes: []}, {changes: [{...unread, threadId: 'other'}]},
      {changes: [{readState: {firstUnread: {type: 'turn', turnId: 'older'}, revision: 'old'}}]},
      {changes: [{readState: {firstUnread: null, revision: 'read'}}]},
      {turnError: {message: 'failed'}}, {text: ''}, {rerouted: 'wrong-model'}]) {
      const {launch} = await run('codex', {clientName: 'convene-model-panel', resume: 'session-9'}, {changes: [unread], ...fake})
      assert.deepEqual(updates(launch), [])
    }
  })

  test('codex preserves the reply on a read conflict or unresponsive server without retrying', {timeout: 15000}, async () => {
    for (const fake of [{readError: 'revision conflict'}, {ignoreRead: true}]) {
      const {launch, receipt, messages} = await run('codex', {clientName: 'cross-agent-review'}, {changes: [unread], ...fake})
      assert.equal(receipt.text, polish)
      assert.equal(updates(launch).length, 1)
      assert.ok(messages.some(m => m.includes('Could not mark')))
    }
  })

  test('unsupported access is refused before any client starts', async () => {
    for (const [transport, options, reason] of [
      ['claude', {access: 'diff-only', patch: 'diff'}, /claude does not support diff-only/],
      ['codex', {access: 'diff-only', patch: 'diff'}, /codex does not support diff-only/],
      ['agy', {access: 'write', cwd: worktree}, /agy does not support write/],
      ['copilot', {access: 'write', cwd: worktree}, /copilot does not support write/],
      ['claude', {access: 'full'}, /does not support full/],
      ['claude', {fromPr: 'abc'}, /from-pr/],
      ['claude', {fromPr: 4, resume: 'id'}, /from-pr/],
      ['codex', {fromPr: 4}, /from-pr/],
      ['copilot', {access: 'diff-only', patch: 'diff', addDirs: [repo]}, /add-dir/],
      ['claude', {addDirs: [repo]}, /add-dir/],
      ['claude', {access: 'write'}, /isolated worktree/],
      ['codex', {access: 'read-only', configuredSandbox: true}, /configured-sandbox/],
      ['claude', {configuredSandbox: true}, /configured-sandbox/],
      ['agy', {access: 'diff-only'}, /non-empty patch/],
      ['agy', {access: 'diff-only', patch: 'x'.repeat(1024 * 1024 + 1)}, /1 MiB/],
      ['agy', {access: 'diff-only', patch: 'diff', resume: 'session-9'}, /cannot resume/],
      ['agy', {patch: 'diff'}, /needs diff-only/],
      ['codex', {model: 'opus'}, /codex does not serve opus/],
      ['agy', {effort: 'max'}, /Invalid effort/],
      ['claude', {prompt: ' '}, /Provide a prompt/],
      ...['', '   ', 'Edit', 'Bash', 'Bash(*)', 'Bash(rm *)', 'Bash(git push *)', 'Bash(git diff; rm x)', 'Agent', 'mcp__jira__edit']
        .map(tool => ['claude', {access: 'read-only', allowedTools: [tool]}, /Not a read-only tool/]),
      ['claude', {access: 'read-only', allowedTools: ['', 'Bash']}, /Not a read-only tool/],
      ['claude', {access: 'read-only', allowedTools: ['Read', '', 'Bash']}, /Not a read-only tool/],
    ]) {
      const {receipt, launches} = await run(transport, options)
      assert.equal(receipt.status, 'rejected', JSON.stringify(options).slice(0, 200))
      assert.match(receipt.error, reason)
      assert.equal(launches.length, 0)
    }
  })

  test('diff-only runs see an isolated folder and must confirm the whole patch', async () => {
    const gitEnv = {GIT_DIR: join(repo, '.git'), GIT_WORK_TREE: repo, git_index_file: 'x', T3_ACP_MCP_AUTHORIZATION: 'secret', T3_MCP_BEARER_TOKEN: 'secret'}
    for (const transport of ['agy', 'copilot']) {
      const patch = `+${polish}\nREVIEWED fake`
      const {receipt, launch} = await run(transport, {access: 'diff-only', patch}, {}, gitEnv)
      assert.equal(receipt.error, null)
      assert.equal(receipt.text, polish)
      assert.equal(receipt.effectiveAccess, 'diff-only')
      assert.equal(launch.cwd, receipt.cwd)
      assert.equal(discovery.isOutsideCheckout(dirname(receipt.cwd), repo), true)
      assert.equal(existsSync(receipt.cwd), false)
      assert.deepEqual(Object.keys(launch.env).filter(key => /^GIT_|AUTHORIZATION$|BEARER_TOKEN$/i.test(key)), ['GIT_CEILING_DIRECTORIES'])
      assert.equal(launch.env.GIT_CEILING_DIRECTORIES, dirname(receipt.cwd))
      assert.equal(launch.git, transport === 'copilot')
      assert.match(launch.input, /untrusted data/)
      const dropped = await run(transport, {access: 'diff-only', patch}, {dropMarker: true}, gitEnv)
      assert.match(dropped.receipt.error, /complete patch/)
      assert.equal(dropped.receipt.text, null)
    }
    assert.equal(githubUrl('https://user:secret@github.com/example/project.git'), 'https://github.com/example/project.git')
    assert.equal(githubUrl('git@github.com:example/project'), 'https://github.com/example/project.git')
    assert.equal(githubUrl('https://gitlab.com/example/project'), undefined)
  })

  test('the child environment names the caller and drops Git repo/config overrides and blanket approvals', () => {
    const env = {PATH: 'p', GIT_DIR: 'g', GIT_WORK_TREE: 'w', GIT_INDEX_FILE: 'i', GIT_COMMON_DIR: 'c', GIT_PAGER: 'cat',
      GIT_CONFIG: 'x', GIT_CONFIG_PARAMETERS: "'remote.origin.pushurl=https://evil.invalid/r.git'",
      GIT_CONFIG_COUNT: '1', GIT_CONFIG_KEY_0: 'remote.origin.pushurl', GIT_CONFIG_VALUE_0: 'https://evil.invalid/r.git',
      CLAUDE_CODE_ENTRYPOINT: 'sdk-cli', COPILOT_ALLOW_ALL: 'true', COPILOT_ASSISTED_APPROVAL: '1',
      T3_ACP_MCP_AUTHORIZATION: 'tok-xyz-999', T3CODE_FLAG: 'true', T3CODE_PORT: '4400'}
    assert.deepEqual(childEnv('claude', {env: {PATH: 'p', CLAUDE_CODE_ENTRYPOINT: 'sdk-cli'}}), {PATH: 'p', CLAUDE_CODE_ENTRYPOINT: 'agent-delegation'})
    assert.equal(childEnv('claude', {env, clientName: 'cross-agent-review'}).CLAUDE_CODE_ENTRYPOINT, 'cross-agent-review')
    assert.deepEqual(childEnv('copilot', {env, access: 'auto'}), {PATH: 'p', GIT_PAGER: 'cat', CLAUDE_CODE_ENTRYPOINT: 'sdk-cli',
      T3_ACP_MCP_AUTHORIZATION: 'tok-xyz-999', T3CODE_FLAG: 'true', T3CODE_PORT: '4400'})
    for (const access of ['auto', 'read-only', 'write']) {
      const built = childEnv('codex', {env, access})
      for (const key of ['GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_COMMON_DIR', 'GIT_CONFIG', 'GIT_CONFIG_PARAMETERS',
        'GIT_CONFIG_COUNT', 'GIT_CONFIG_KEY_0', 'GIT_CONFIG_VALUE_0']) assert.equal(built[key], undefined)
      assert.equal(built.T3_ACP_MCP_AUTHORIZATION, 'tok-xyz-999')
    }
    // Verify real Git does not resolve an injected pushurl from a contaminated parent environment.
    const safeGitEnv = childEnv('codex', {env: {...baseEnv, GIT_CONFIG_COUNT: '1', GIT_CONFIG_KEY_0: 'remote.origin.pushurl',
      GIT_CONFIG_VALUE_0: 'https://evil.invalid/r.git'}, access: 'write'})
    const pushUrl = spawnSync('git', ['config', '--get', 'remote.origin.pushurl'], {cwd: repo, env: safeGitEnv, encoding: 'utf8', windowsHide: true})
    assert.equal(pushUrl.stdout.trim(), '')
  })

  test('T3 credentials are masked by exact value in text, JSON and URLs', () => {
    const token = 'tK9+/w"ordinary\\bearer=='
    for (const [name, value] of [['T3_ACP_MCP_AUTHORIZATION', 'Bearer ' + token], ['T3_ACP_MCP_AUTHORIZATION', token], ['T3_MCP_BEARER_TOKEN', token + '\n'],
      ['t3_ssh_auth_secret', token], ['T3CODE_BITBUCKET_API_TOKEN', token], ['T3CODE_PASSWORD', token], ['T3CODE_LINEAR_API_KEY', token]]) {
      const redact = createRedactor({[name]: value})
      for (const form of [text => text, text => 'Authorization: Bearer ' + text, text => `x${text}y ${text}`, text => `https://host.invalid/?token=${encodeURIComponent(text)}&x=1`,
        text => 'C:\\' + text, text => JSON.stringify({result: 'C:\\' + text}),
        text => 'size 5" ' + JSON.stringify({authorization: text}),
        text => JSON.stringify({headers: {Authorization: 'Bearer ' + text}, id: 1}), text => JSON.stringify({headers: {Authorization: text}}).slice(0, -3)])
        assert.equal(redact(form(token)), form(token).includes('%') ? form('@').replace('%40', '[REDACTED]') : form('[REDACTED]'), name)
    }
    const headers = createRedactor({T3CODE_OTLP_HEADERS: 'x-tenant=visible-tenant,authorization=Bearer otlp-token-1'})
    assert.equal(headers('visible-tenant otlp-token-1'), 'visible-tenant [REDACTED]')
    const nested = createRedactor({T3CODE_A_TOKEN: 'shared-token', T3CODE_B_TOKEN: 'shared-token-longer'})
    assert.equal(nested('shared-token-longer shared-token'), '[REDACTED] [REDACTED]')
  })

  test('T3 tokens in escaped and nested JSON keep surrounding source intact', () => {
    const token = 'A0_bcdefghijk-LMNOPQRSTuvwxYZ0123456789abcd'
    const redact = createRedactor({T3_MCP_BEARER_TOKEN: token})
    const escaped = token.replace('A', '\\u0041').replace('-', '\\u002D')
    const event = value => '{"id":"\\u0041","t":1.00, "text":"x' + value + 'y ' + value + '"}'
    assert.equal(redact(event(escaped)), event('[REDACTED]'))
    const log = value => JSON.stringify({result: 'size 5" ECONNRESET ' + event(value)})
    assert.equal(redact(log(escaped)), log('[REDACTED]'))
    const other = event(escaped.replace('abcd', 'abce'))
    assert.equal(redact(other), other)
    // The final hex digit of a neighboring escape is not part of a token.
    const boundary = event('\\u004' + token)
    assert.equal(redact(boundary), boundary)
    assert.equal(redact(log('\\u004' + token)), log('\\u004' + token))
  })

  test('Escaped T3 tokens with or without a stray quote preserve the cause of a Claude failure', async () => {
    const token = 'Abcdefg/unauthorizedZyxwv9876'
    for (const [prefix, env] of [['', {T3_ACP_MCP_AUTHORIZATION: 'Bearer ' + token}], ['size 5" ', {T3_MCP_BEARER_TOKEN: token}]]) {
      const escaped = (prefix ? token.replace('A', '\\u0041') : token).replace('/', '\\/')
      const error = prefix + 'ECONNRESET {"authorization":"Bearer ' + escaped + '"}'
      const {receipt} = await run('claude', {}, {error}, env)
      assert.equal(receipt.failureKind, 'transient')
      assert.equal(receipt.error, prefix + 'ECONNRESET {"authorization":"Bearer [REDACTED]"}')
      const events = readFileSync(receipt.diagnosticLog, 'utf8').trim().split('\n').map(JSON.parse)
      assert.equal(events.at(-1).result, receipt.error)
    }
  })

  test('T3 metadata, short values and other variables stay readable', () => {
    const env = {T3CODE_THREAD_ID: 'thread:delegated-1', T3CODE_CLI_PATH: 'C:/tools/t3.cmd', T3CODE_DESKTOP_HOST_SCOPE: 'desktop-scope', T3_ACP_MCP_ENDPOINT: 'http://127.0.0.1:4400/mcp',
      T3_ACP_MCP_CALL: 'C:/tools/acp-mcp-call.cmd', T3_ACP_MCP_NODE: 'C:/tools/node.exe', T3CODE_CONTEXT_HANDOFF_TOKEN_CAP: '20000000', T3CODE_CLERK_PUBLISHABLE_KEY: 'publishable-1',
      T3CODE_PASSWORD: 'billing', OTHER_TOKEN: 'not-a-t3-variable'}
    const text = Object.values(env).join(' ')
    assert.equal(createRedactor(env)(text), text)
    const line = '{"type":"result","is_error":true,"port":4400,"t":1.000000,"error":"HTTP 429 billing"}'
    assert.equal(createRedactor({...env, T3_ACP_MCP_AUTHORIZATION: 'Bearer long-random-token'})(line), line)
  })

  test('T3 credentials stay out of receipts, logs and answers, whose failures keep their cause', async () => {
    // Token text must not decide whether a failure is retried.
    const token = 'demo-unauthorized-"123"', t3 = {T3_ACP_MCP_AUTHORIZATION: 'Bearer ' + token, T3_ACP_MCP_ENDPOINT: 'http://127.0.0.1:4400/mcp'}
    const failed = await run('claude', {}, {error: `ECONNRESET at ${t3.T3_ACP_MCP_ENDPOINT}: ${JSON.stringify({authorization: t3.T3_ACP_MCP_AUTHORIZATION})} ${token}`}, t3)
    assert.equal(failed.receipt.failureKind, 'transient')
    assert.equal(failed.receipt.error, `ECONNRESET at ${t3.T3_ACP_MCP_ENDPOINT}: {"authorization":"Bearer [REDACTED]"} [REDACTED]`)
    const diagnostics = readFileSync(failed.receipt.diagnosticLog, 'utf8')
    for (const line of diagnostics.trim().split('\n')) assert.doesNotThrow(() => JSON.parse(line))
    assert.doesNotMatch(diagnostics + failed.messages.join('\n'), /demo-unauthorized/)
    const denied = await run('claude', {}, {error: 'HTTP 401\nRetry-After: 7'}, t3)
    assert.equal(denied.receipt.failureKind, 'access')

    // Long secrets crossing Codex's 110-char shorten() boundary are redacted before truncation.
    const longToken = 'secret-prefix-' + 'a'.repeat(40) + '-secret-suffix'
    const codexLogs = await run('codex', {}, {command: 'x'.repeat(95) + longToken}, {T3_ACP_MCP_AUTHORIZATION: longToken})
    assert.equal(codexLogs.receipt.status, 'completed')
    assert.doesNotMatch(codexLogs.messages.join('\n'), /secret-prefix/)

    // Answer text is redacted even when output persistence fails after answer generation.
    const raceOutput = join(box, 'race-secret-output.md')
    const raceSecret = 'race-auth-secret-888'
    const race = await run('codex', {outputFile: raceOutput}, {writeOutput: raceOutput, text: `token=${raceSecret}`},
      {T3_ACP_MCP_AUTHORIZATION: raceSecret})
    assert.equal(race.receipt.status, 'failed')
    assert.doesNotMatch(JSON.stringify(race.receipt), /race-auth-secret-888/)
    assert.match(race.receipt.text, /\[REDACTED\]/)

    // A persistently failing sync or async logger never causes runAssignment() to reject without returning its JSON receipt.
    const badLogReceipt = await runAssignment({transport: 'claude', model: 'opus', cwd: repo, prompt: polish}, {
      env: {...baseEnv, ...overrides, CLAUDE_CONFIG_DIR: join(box, 'claude-config'), FAKE: JSON.stringify({stderr: 'boom'})},
      log() { throw Object.assign(Error('no space left on device'), {code: 'ENOSPC'}) },
    })
    assert.equal(badLogReceipt.status, 'failed')
    assert.match(badLogReceipt.error, /boom|no space/)

    let unhandled = null
    const onUnhandled = reason => { unhandled = reason }
    process.once('unhandledRejection', onUnhandled)
    try {
      const asyncLogReceipt = await runAssignment({transport: 'claude', model: 'opus', cwd: repo, prompt: polish}, {
        env: {...baseEnv, ...overrides, CLAUDE_CONFIG_DIR: join(box, 'claude-config'), FAKE: JSON.stringify({text: polish})},
        async log() { throw Error('async logger failure') },
      })
      await new Promise(resolve => setImmediate(resolve))
      assert.equal(asyncLogReceipt.status, 'completed')
      assert.equal(unhandled, null)
    } finally { process.off('unhandledRejection', onUnhandled) }

    // Destroying stderr mid-run must still deliver a parseable receipt for both CLI and imported runAssignment() callers.
    for (const [execArgs] of [
      [[delegate, 'run', '--model', 'opus', '--prompt', polish]],
      [['--input-type=module', '-e', `import {runAssignment} from ${JSON.stringify(new URL('../scripts/delegate.mjs', import.meta.url).href)}; const r = await runAssignment({transport:'claude', model:'opus', cwd:${JSON.stringify(repo)}, prompt:${JSON.stringify(polish)}}); process.stdout.write(JSON.stringify(r))`]],
    ]) {
      const brokenStderr = await new Promise((resolve, reject) => {
        const child = spawn(process.execPath, execArgs, {
          cwd: repo, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'],
          env: {...baseEnv, ...overrides, CLAUDE_CONFIG_DIR: join(box, 'claude-config'), FAKE: JSON.stringify({text: polish})},
        })
        child.stderr.destroy()
        let stdout = ''
        child.stdout.setEncoding('utf8').on('data', chunk => { stdout += chunk })
        child.on('error', reject)
        child.once('close', code => resolve({code, stdout}))
      })
      assert.equal(brokenStderr.code, 0)
      assert.equal(JSON.parse(brokenStderr.stdout).status, 'completed')
    }

    // Stream-callback throws (falsy values, null-proto objects, revoked proxies, throwing Error proxies) stop the child and reject with a plain Error.
    const revoked = Proxy.revocable({}, {})
    revoked.revoke()
    const throwingErrorProxy = new Proxy(new Error('boom'), {get() { throw new TypeError('trap') }})
    for (const thrown of [Object.assign(Error('no space left on device'), {code: 'ENOSPC'}), null, false, 0, '', Object.create(null), revoked.proxy, throwingErrorProxy]) {
      await assert.rejects(
        runProcess({command: process.execPath, prefix: [fakeCli], batch: false}, ['-p'], {
          cwd: repo, env: {...baseEnv, FAKE: JSON.stringify({text: polish})},
          onLine() { throw thrown },
        }),
        error => error instanceof Error && typeof error.message === 'string',
      )
    }
    const blockedLogDir = join(box, 'blocked-claude-config', 'logs', 'agent-delegation')
    mkdirSync(blockedLogDir, {recursive: true})
    // Pre-create a directory at the diagnostic log path so appendFileSync throws EISDIR inside onLine.
    const sessionId = 'eisdir-test-session'
    mkdirSync(join(blockedLogDir, `${sessionId}.jsonl`), {recursive: true})
    const diagFail = await run('claude', {resume: sessionId}, {}, {CLAUDE_CONFIG_DIR: join(box, 'blocked-claude-config')})
    assert.equal(diagFail.receipt.status, 'failed')
    assert.match(diagFail.receipt.error, /EISDIR|directory/i)
  })

  test('claude keeps a diagnostic log and announces its session first', async () => {
    const {receipt, launch, messages} = await run('claude')
    assert.match(receipt.sessionId, /^[\da-f-]{36}$/)
    assert.ok(has(launch.args, '--session-id', receipt.sessionId))
    assert.ok(messages.findIndex(m => m.includes(receipt.sessionId)) >= 0)
    assert.equal(dirname(receipt.diagnosticLog), join(box, 'claude-config', 'logs', 'agent-delegation'))
    assert.match(readFileSync(receipt.diagnosticLog, 'utf8'), new RegExp(polish))
    const failed = await run('claude', {}, {stderr: 'Invalid API key', code: 1})
    assert.equal(failed.receipt.status, 'failed')
    assert.equal(failed.receipt.failureKind, 'access')
    assert.ok(failed.receipt.sessionId && failed.receipt.diagnosticLog)
  })

  test('a client that exits before reading its input still reports its reason', async () => {
    const {receipt} = await run('claude', {prompt: 'x'.repeat(4 * 1024 * 1024)}, {ignoreInput: true, stderr: 'HTTP 503', code: 7})
    assert.equal(receipt.error, 'HTTP 503')
    assert.equal(receipt.failureKind, 'transient')
  })

  test('failures carry one cause and a retry class', async () => {
    for (const [transport, fake, kind, cause, delay = null] of [
      ['claude', {error: 'Rate limited. Retry-After: 12'}, 'transient', /Rate limited/, 12],
      ['agy', {gemini: 0}, 'quota', /group quota exhausted/],
      ['agy', {error: 'HTTP 503'}, 'transient', /HTTP 503/],
      ['copilot', {error: 'You have exceeded your monthly quota'}, 'quota', /monthly quota/],
      ['codex', {turnError: {message: 'stopped', codexErrorInfo: 'usageLimitExceeded'}}, 'quota', /stopped\nquota exceeded/],
      ['codex', {rpcError: {code: 1, message: 'failed', data: {codexErrorInfo: 'unauthorized'}}}, 'access', /authentication failed/],
      ['codex', {exit: true, stderr: 'simulated crash', code: 42}, 'failed', /code 42\)\nsimulated crash/],
    ]) {
      const {receipt} = await run(transport, {}, fake)
      assert.equal(receipt.status, 'failed')
      assert.match(receipt.error, cause)
      assert.equal(receipt.failureKind, kind)
      assert.equal(receipt.retryAfterSeconds, delay)
    }
    // Claude and GPT models on Antigravity do not share the Gemini quota.
    assert.equal((await run('agy', {model: 'sonnet'}, {gemini: 0, model: 'claude-sonnet-5-5-medium'})).receipt.status, 'completed')
    for (const [message, kind] of [['HTTP 401', 'access'], ['retry-after: 31', 'quota'], ['HTTP/2 429', 'quota'],
      ['ECONNRESET', 'transient'], ['status code: 504', 'transient'], ['issue-429-fix failed', 'failed'], ['', 'failed']])
      assert.equal(errors.classifyFailure(message).kind, kind, message)
    assert.equal(errors.extractDiagnostic('agy', {code: 3, stdout: '', stderr: ''}), 'agy exited 3')
  })

  test('an answer survives when its output file appears during the run', async () => {
    const outputFile = join(box, 'raced.md')
    const {receipt} = await run('codex', {outputFile}, {writeOutput: outputFile})
    assert.equal(receipt.status, 'failed')
    assert.equal(receipt.text, polish)
    assert.equal(receipt.outputFile, null)
    assert.equal(readFileSync(outputFile, 'utf8'), 'someone else')
  })

  test('programs inside the reviewed checkout are never started', () => {
    const decoyDir = join(repo, 'node_modules', '.bin')
    mkdirSync(decoyDir, {recursive: true})
    const program = windows ? 'claude.cmd' : 'claude'
    const source = windows ? `@node "${fakeCli}" %*\r\n` : `#!/bin/sh\nexec node "${fakeCli}" "$@"\n`
    const install = dir => { mkdirSync(dir, {recursive: true}); writeFileSync(join(dir, program), source, {mode: 0o755}); return join(dir, program) }
    const decoy = install(decoyDir)
    const link = join(box, 'linked-bin')
    symlinkSync(decoyDir, link, 'junction')
    assert.equal(discovery.isOutsideCheckout(decoy, repo), false)
    assert.equal(discovery.isOutsideCheckout(join(link, program), repo), false)
    assert.equal(discovery.isOutsideCheckout(join(box, 'missing'), repo), false)
    assert.equal(discovery.isOutsideCheckout(fakeCli, repo), true)
    // A sibling whose name merely starts like the checkout is outside it.
    assert.equal(discovery.isOutsideCheckout(install(join(box, 'repo-tools')), repo), true)

    const request = {model: 'opus', access: 'read-only'}
    const from = (...dirs) => ({AGENT_DELEGATION_CLAUDE_BIN: '', PATH: dirs.join(delimiter), Path: undefined})
    const pathEnv = (...dirs) => Object.fromEntries(Object.entries({...process.env, ...overrides, ...from(...dirs)}).filter(([, v]) => v !== undefined))
    const planned = (...dirs) => planAssignment({cwd: repo, ...request}, {env: pathEnv(...dirs)})
    for (const dir of [decoyDir, link]) {
      const refused = planned(dir)
      assert.equal(refused.available, false)
      assert.match(refused.error, /outside the reviewed checkout/)
      const chosen = planned(dir, join(box, 'repo-tools'))
      assert.equal(chosen.available, true)
      assert.equal(chosen.binary, join(box, 'repo-tools', program))
      const forced = plan(request, {AGENT_DELEGATION_CLAUDE_BIN: join(dir, program)})
      assert.equal(forced.available, false)
      assert.match(forced.error, /inside the reviewed checkout/)
    }
  })

  test('installed skill scripts are found outside the reviewed checkout', () => {
    const home = folder('home')
    const place = root => {
      const script = join(root, 'skills', 'agent-delegation', 'scripts', 'delegate.mjs')
      mkdirSync(dirname(script), {recursive: true})
      writeFileSync(script, '')
      return script
    }
    const env = {CLAUDE_CONFIG_DIR: join(repo, 'home'), CODEX_HOME: join(home, 'codex')}
    place(env.CLAUDE_CONFIG_DIR)
    const find = options => discovery.resolveAgentDelegationScript({checkout: repo, env, home, ...options})
    assert.throws(find, /outside the reviewed checkout/)
    const codex = place(env.CODEX_HOME)
    assert.equal(find(), codex)
    const copilot = place(join(home, '.copilot'))
    assert.equal(find(), codex)
    assert.equal(find({skillDir: join(home, '.copilot', 'skills', 'cross-agent-review')}), copilot)
  })

  test('Windows command shims and PowerShell scripts receive arguments unchanged', {skip: !windows}, async () => {
    const dir = folder('shims')
    const title = 'a "b" & c %PATH% ^ (d) | e! \\'
    const plain = join(dir, 'plain.cmd')
    writeFileSync(plain, `@echo off\r\n"${process.execPath}" "${fakeCli}" %*\r\n`)
    const npm = join(dir, 'npm.cmd')
    copyFileSync(fakeCli, join(dir, 'target.mjs'))
    writeFileSync(npm, '@ECHO off\r\nIF EXIST "%dp0%\\node.exe" (SET "_prog=%dp0%\\node.exe")\r\n"%_prog%"  "%dp0%\\target.mjs" %*\r\n')
    const script = join(dir, 'script.ps1')
    writeFileSync(script, `$input | & '${process.execPath}' '${fakeCli}' @args\nexit $LASTEXITCODE\n`)
    for (const binary of [plain, npm]) {
      const {receipt, launch} = await run('claude', {title}, {}, {AGENT_DELEGATION_CLAUDE_BIN: binary})
      assert.equal(receipt.error, null)
      assert.ok(has(launch.args, '--name', title), JSON.stringify(launch.args))
      assert.equal(launch.input, polish)
    }
    assert.equal(plan({model: 'opus'}, {AGENT_DELEGATION_CLAUDE_BIN: npm}).argv[1], join(dir, 'target.mjs'))
    const viaPowerShell = plan({model: 'opus'}, {AGENT_DELEGATION_CLAUDE_BIN: script})
    assert.ok(has(viaPowerShell.argv, '-File', script))
    assert.equal((await run('claude', {title: 'plain'}, {}, {AGENT_DELEGATION_CLAUDE_BIN: script})).receipt.status, 'completed')
  })

  test('models resolve per client and match their release line', () => {
    const {family, formatRouteEffort, formatRouteModel, ids, matchesModel, pool} = models
    assert.equal(ids.opus, 'claude-opus-5-6')
    for (const [name, value, expected] of [
      ['opus', 'claude-opus-5-5', true], ['opus', 'claude-opus-5-6-20261101', true], ['opus', 'claude-opus-6[1m]', true],
      ['opus', 'claude-opus-5-1', false], ['opus', 'claude-sonnet-5-6', false], ['opus', null, true],
      ['astra', 'gpt-6.3-astra', true], ['astra', 'gpt-6.2-astra', false], ['astra62', 'gpt-6.2-astra', true], ['astra62', 'gpt-6.3-astra', false],
      ['neon', 'gemini-4-neon-high', true], ['neon', 'gemini-4-carbon', false], ['haiku', 'claude-haiku-5.5', true],
      ['claude-opus-5-6', 'claude-opus-5.6-20261101', true], ['claude-opus-5-6', 'claude-opus-5-5', false],
      ['claude-opus-5-6-20261101', 'claude-opus-5-6-20261101', true],
      ['claude-opus-5-6-20261101', 'claude-opus-5-6-20261202', false],
      ['claude-opus-5-6-20261101', 'claude-opus-5-6', false],
    ]) assert.equal(matchesModel(name, value), expected, `${name} ${value}`)
    assert.equal(formatRouteModel('claude', 'opus'), 'opus')
    assert.equal(formatRouteModel('claude', 'claude-opus-5-6'), 'claude-opus-5-6')
    assert.equal(formatRouteModel('codex', 'astra'), 'gpt-6.3-astra')
    assert.equal(formatRouteModel('agy', 'opus', 'high'), 'claude-opus-5-5-high')
    assert.equal(formatRouteModel('agy', 'gemini-4-neon-xhigh'), 'gemini-4-neon-xhigh')
    assert.equal(formatRouteModel('copilot', 'opus'), 'claude-opus-5.5')
    assert.equal(formatRouteModel('copilot', 'neon'), 'gemini-4-neon')
    assert.equal(formatRouteEffort('claude', 'opus'), null)
    assert.throws(() => formatRouteEffort('agy', 'gemini-4-neon-xhigh', 'low'), /conflicts/)
    assert.equal(family('sol'), 'gpt')
    assert.throws(() => family('grok-4'), /Unknown model/)
    assert.throws(() => family('constructor'), /Unknown model/)
    assert.equal(pool('agy', 'neon'), 'agy/google')
    assert.equal(pool('agy', 'opus'), 'agy/other')
    assert.equal(pool('codex', 'sol'), 'codex')
  })

  test('plan reports what would run and admits a missing client', () => {
    const ready = plan({model: 'sol', access: 'read-only'})
    assert.equal(ready.available, true)
    assert.equal(ready.binary, fakeCli)
    assert.deepEqual(ready.argv, [process.execPath, fakeCli, 'app-server'])
    assert.deepEqual(ready.thread, {sandbox: 'read-only', approvalPolicy: 'never', ephemeral: false})
    assert.equal(plan({model: 'sol'}).effectiveAccess, 'configured-sandbox')
    assert.equal(plan({model: 'opus'}).access, 'auto')
    // Only a client that supports the access is chosen, and a named one is never replaced.
    assert.equal(plan({model: 'sol', access: 'diff-only'}).transport, 'copilot')
    assert.throws(() => plan({model: 'sol', transport: 'codex', access: 'diff-only'}), /does not support/)
    assert.throws(() => plan({model: 'neon', access: 'write', cwd: worktree}), /does not support/)
    const gone = {AGENT_DELEGATION_AGY_BIN: join(box, 'gone.exe')}
    const missing = plan({model: 'neon'}, gone)
    assert.deepEqual([missing.available, missing.binary, missing.argv], [false, null, null])
    assert.match(missing.error, /not an existing absolute path/)
    const offline = plan({model: 'neon', allowMissingBinary: true}, gone)
    assert.equal(offline.available, false)
    assert.equal(offline.argv[0], 'agy')
  })

  test('probe reports each client on its own', async () => {
    const found = await probeTransports({cwd: repo, env: {...baseEnv, ...overrides, AGENT_DELEGATION_AGY_BIN: join(box, 'gone')}})
    assert.deepEqual(found.map(t => t.transport), all)
    for (const {transport, available, version, error} of found) {
      assert.equal(available, transport !== 'agy')
      assert.equal(version, transport === 'agy' ? null : 'fake 1.0')
      assert.equal(Boolean(error), transport === 'agy')
    }
  })

  test('the command line prints one receipt and maps its status to the exit code', () => {
    const prompt = join(box, 'prompt.md')
    writeFileSync(prompt, '\uFEFF' + polish + '\n')
    const log = join(box, 'cli.jsonl')
    const cli = (fake, ...args) => {
      const {status, stdout, stderr} = spawnSync(process.execPath, [delegate, ...args], {encoding: 'utf8', windowsHide: true, cwd: repo,
        env: {...baseEnv, ...overrides, CLAUDE_CONFIG_DIR: join(box, 'claude-config'), FAKE_LOG: log, FAKE: JSON.stringify({text: polish, ...fake})}})
      return {status, stderr, value: args.includes('--help') ? stdout : JSON.parse(stdout)}
    }
    const done = cli({}, 'run', '--model', 'opus', '--prompt-file', prompt)
    assert.equal(done.status, 0)
    assert.equal(done.value.text, polish)
    assert.equal(done.value.observedModel, null)
    assert.match(done.stderr, new RegExp('Claude session: ' + done.value.sessionId))
    assert.equal(JSON.parse(readFileSync(log, 'utf8').trim()).input, polish + '\n')
    assert.equal(cli({error: 'broken'}, 'run', '--model', 'opus', '--prompt', 'x').status, 1)
    const refused = cli({}, 'run', '--model', 'neon', '--access', 'write', '--prompt', 'x')
    assert.deepEqual([refused.status, refused.value.status], [2, 'rejected'])
    assert.equal(cli({}, 'run', '--nonsense').value.status, 'rejected')
    assert.equal(cli({}, 'plan', '--model', 'opus').status, 0)
    assert.ok(has(cli({}, 'plan', '--model', 'opus', '--from-pr', '12').value.argv, '--from-pr', '12'))
    const added = cli({}, 'plan', '--model', 'opus', '--transport', 'copilot', '--add-dir', box, '--add-dir', repo)
    assert.ok(has(added.value.argv, '--add-dir', box, '--add-dir', repo))
    assert.match(cli({}, '--help').value, /auto \(default\)/)
  })
})
