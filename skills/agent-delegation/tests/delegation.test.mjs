import assert from 'node:assert/strict'
import {execFileSync, spawn, spawnSync} from 'node:child_process'
import {copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, symlinkSync, writeFileSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {delimiter, dirname, join} from 'node:path'
import {after, describe, test} from 'node:test'
import {fileURLToPath} from 'node:url'
import {discovery, errors, models, planAssignment, probeTransports, runAssignment} from '../scripts/delegate.mjs'
import {childEnv, createRedactor, redactJsonLine} from '../scripts/lib/env.mjs'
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
    const gitEnv = {GIT_DIR: join(repo, '.git'), GIT_WORK_TREE: repo, git_index_file: 'x', T3_ACP_MCP_AUTHORIZATION: 'secret'}
    for (const transport of ['agy', 'copilot']) {
      const patch = `+${polish}\nREVIEWED fake`
      const {receipt, launch} = await run(transport, {access: 'diff-only', patch}, {}, gitEnv)
      assert.equal(receipt.error, null)
      assert.equal(receipt.text, polish)
      assert.equal(receipt.effectiveAccess, 'diff-only')
      assert.equal(launch.cwd, receipt.cwd)
      assert.equal(discovery.isOutsideCheckout(dirname(receipt.cwd), repo), true)
      assert.equal(existsSync(receipt.cwd), false)
      assert.deepEqual(Object.keys(launch.env).filter(key => /^GIT_|AUTHORIZATION$/i.test(key)), ['GIT_CEILING_DIRECTORIES'])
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

  test('T3 secrets include compact, numbered and acronym names across env, JSON, headers and URLs', () => {
    for (const name of ['APIKey', 'APIKEY', 'AUTHTOKEN', 'ACCESS_TOKEN2', 'API_KEY2', 'secretkey', 'DEBUG_TOKEN', 'fileEncryptionKey',
      'ACCESSKEY', 'SESSIONTOKEN', 'APITOKEN', 'ENCRYPTIONKEY', 'signingkey', 'dbpassword', 'ServiceCredentials', 'authHeader', 'SECRET_ID']) {
      const redact = createRedactor({
        [`T3CODE_${name}`]: 'env-secret', T3_ACP_MCP_CALL: JSON.stringify({[name]: 'json-secret'}),
        T3CODE_URL: `/rpc?${name}=query-secret`, T3CODE_HEADERS: `X-${name}: header-secret`,
      })
      for (const secret of ['env-secret', 'json-secret', 'query-secret', 'header-secret'])
        assert.equal(redact(`error: ${secret}`), 'error: [REDACTED]', name)
    }
    for (const name of ['monkey', 'keyboard', 'author', 'maxTokens', 'MAXTOKENS', 'TOKEN_LIMIT', 'AUTH_MODE', 'keyId']) {
      const redact = createRedactor({[`T3CODE_${name}`]: 'ordinary-value', T3_ACP_MCP_CALL: JSON.stringify({[name]: 'ordinary-value'})})
      assert.equal(redact('ordinary-value'), 'ordinary-value', name)
    }
  })

  test('T3 short credentials in URLs, CLI flags and headers preserve adjacent punctuation and non-secret numbers', () => {
    for (const secret of ['abc', '4400', '401', '0000', 'auth', 'a:b']) {
      const encoded = '%' + secret.charCodeAt(0).toString(16) + secret.slice(1)
      const redact = createRedactor({T3CODE_WS_URL: `ws://user:${encodeURIComponent(secret)}@server.invalid/old`})
      assert.equal(redact(`ws://user:${encoded}@mirror.invalid/other?%74oken=${encoded}, HTTP 401`),
        'ws://user:[REDACTED]@mirror.invalid/other?%74oken=[REDACTED], HTTP 401')
      assert.equal(redact(`tool --api-key ${secret} --TOKEN="${secret}" invalid key=${secret}. X-Api-Key: ${secret}!`),
        'tool --api-key [REDACTED] --TOKEN="[REDACTED]" invalid key=[REDACTED]. X-Api-Key: [REDACTED]!')
      const ordinary = `port=10000 port=4400 authentication failed HTTP 401 key=${secret}.extra --name ${secret} /?other=${encoded}`
      assert.equal(redact(ordinary), ordinary)
    }
    const user = createRedactor({T3CODE_URL: 'https://abc@host.invalid/'})
    assert.equal(user('https://abc@mirror.invalid/ X-API-KEY: ABC'), 'https://[REDACTED]@mirror.invalid/ X-API-KEY: ABC')
    const padded = createRedactor({T3CODE_PIN: '000000', T3CODE_PASSWORD: 'p[123]ss'})
    assert.equal(padded('port=1000000 pin=000000 p[123]ss'), 'port=1000000 pin=[REDACTED] [REDACTED]')
  })

  test('T3 distinctive short credentials are masked anywhere except inside longer numbers and words', () => {
    for (const [secret, larger] of [
      ['x7Qz9', 'x7Qz90 ax7Qz9 x7Qz9_id X7QZ9'], ['a1b2', 'a1b2c 0a1b2'],
      ['000000', 'port=1000000 0000001'], ['0123456789012345', '10123456789012345 01234567890123456'],
    ]) {
      const redact = createRedactor({[/^\d+$/.test(secret) ? 'T3CODE_PIN' : 'T3CODE_PASSWORD']: secret})
      assert.equal(redact(secret), '[REDACTED]')
      assert.equal(redact(`Incorrect API key provided: ${secret}. (${secret})`), 'Incorrect API key provided: [REDACTED]. ([REDACTED])')
      const argv = value => JSON.stringify(['--api-key', value])
      assert.equal(redact(argv(secret)), argv('[REDACTED]'))
      assert.equal(redactJsonLine(JSON.stringify({argv: ['--api-key', secret], message: `argv: ${argv(secret)}`}), redact),
        JSON.stringify({argv: ['--api-key', '[REDACTED]'], message: `argv: ${argv('[REDACTED]')}`}))
      assert.equal(redact(larger), larger)
    }
    for (const secret of ['main', 'oauth', '4400', '0000', '00000', '12345']) {
      const redact = createRedactor({T3CODE_PASSWORD: secret})
      assert.equal(redact(`provided: ${secret} password=${secret}`), `provided: ${secret} password=[REDACTED]`)
    }
  })

  test('T3 fused credential names behave like their separated forms', () => {
    const masked = name => ['', '2'].map(digit => createRedactor({[`T3CODE_${name}${digit}`]: 'ordinary-value'})('ordinary-value') === '[REDACTED]')
    for (const [name, secret] of [['SECRET_ID', true], ['CLIENT_KEY', true], ['CLIENT_SECRET_ID', true], ['SSH_KEYS', true],
      ['REFRESH_TOKEN', true], ['SESSION_PW', true], ['DB_PASSPHRASE', true], ['OAUTH_CLIENT_SECRET_ID', true], ['ACME_JWT', true], ['OAUTH_CLIENT_AUTH', true],
      ['ACME_API_KEY', true], ['ACME_ACCESS_KEY_ID', false], ['ACME_TOKEN_LIMIT', false], ['ACME_CLIENT_SECRET_NAME', false], ['ID_TOKEN', true], ['FILE_ENCRYPTION_KEY', true], ['PASSWORD', true],
      ['ACCESS_KEY_ID', false], ['TOKEN_LIMIT', false], ['AUTH_MODE', false], ['MAX_OUTPUT_TOKENS', false], ['KEY_PATH', false], ['SECRET_NAME', false]]) {
      assert.deepEqual(masked(name), [secret, secret], name)
      assert.deepEqual(masked(name.replaceAll('_', '')), [secret, secret], name)
    }
    const nested = createRedactor({T3_ACP_MCP_CALL: '{"oauthclientsecretid":"ordinary-value"}'})
    assert.equal(nested('x ordinary-value'), 'x [REDACTED]')
    for (const name of ['monkey', 'turnkey', 'monkeyid', 'donkeypath', 'oauth', 'spin', 'keyboard', 'keynote', 'author', 'tokenizer', 'passport', 'secretary'])
      assert.deepEqual(masked(name), [false, false], name)
  })

  test('T3 header pairs resolve name and key labels in any order', () => {
    const orders = [['key', 'name', 'value'], ['name', 'key', 'value'], ['value', 'key', 'name'], ['value', 'name', 'key']]
    const pair = (order, fields) => JSON.stringify(Object.fromEntries(order.map(k => [k, fields[k]])))
    for (const labels of [{key: 'header-record-id', name: 'X-API-Key'}, {key: 'X-API-Key', name: 'record'}]) {
      for (const order of orders) {
        const known = createRedactor({T3CODE_API_KEY: 'abc'})
        assert.equal(known(pair(order, {...labels, value: 'abc'})), pair(order, {...labels, value: '[REDACTED]'}))
        const collected = createRedactor({T3_ACP_MCP_CALL: JSON.stringify({headers: [JSON.parse(pair(order, {...labels, value: 'pair-secret-1'}))]})})
        assert.equal(collected('failed: pair-secret-1 X-API-Key'), 'failed: [REDACTED] X-API-Key')
      }
    }
  })

  test('T3 metadata containers do not inherit sensitivity but keep named credentials', () => {
    const redact = createRedactor({T3CODE_CREDENTIALS: JSON.stringify({
      scope: {roles: ['billing-admin'], token: 'scoped-token-1'}, type: ['oauth-device'], password: 'actual-secret', extra: ['extra-secret'],
    })})
    const denied = 'billing-admin not permitted for oauth-device'
    assert.equal(redact(denied), denied)
    assert.equal(errors.classifyFailure(redact.forClassify('billing-admin not permitted')).kind, 'access')
    for (const secret of ['scoped-token-1', 'actual-secret', 'extra-secret']) assert.equal(redact(secret), '[REDACTED]')
    const metadata = {statusMessage: 'billing account suspended', token: 'nested-token-123'}
    for (const env of [{T3CODE_CREDENTIALS: JSON.stringify({metadata})}, {T3CODE_TOKEN_METADATA: JSON.stringify(metadata)}]) {
      const nested = createRedactor(env)
      assert.equal(nested('billing account suspended nested-token-123'), 'billing account suspended [REDACTED]')
      assert.equal(errors.classifyFailure(nested.forClassify('billing account suspended')).kind, 'access')
    }
  })

  test('T3 literal and punctuated short credentials are masked in context without hiding status codes or versions', () => {
    for (const [secret, ordinary] of [
      ['true', 'is_error: true'], ['null', 'result null'], ['401.', 'Request failed with HTTP 401.'], ['12.34', 'version 12.34'],
      ['(403)', 'status 403 (403)'], ['a:b', 'ratio a:b'],
    ]) {
      const redact = createRedactor({T3CODE_API_KEY: secret})
      assert.equal(redact(ordinary), ordinary)
      assert.equal(redact(`X-API-Key: ${secret}`), 'X-API-Key: [REDACTED]')
      assert.equal(redact(JSON.stringify({apiKey: secret, message: ordinary})), JSON.stringify({apiKey: '[REDACTED]', message: ordinary}))
    }
    const status = createRedactor({T3CODE_PASSWORD: '401.'})
    assert.equal(errors.classifyFailure(status.forClassify('Request failed with HTTP 401.')).kind, 'access')
    const decimal = createRedactor({T3CODE_PIN: '12.34'})
    assert.equal(decimal('{"version":12.34,"pin":12.34}'), '{"version":12.34,"pin":"[REDACTED]"}')
    const mixed = createRedactor({T3CODE_PASSWORD: 'x7Q!9'})
    assert.equal(mixed('provided: x7Q!9'), 'provided: [REDACTED]')
  })

  test('T3 JSON redaction covers duplicate fields, keeps formatting and survives deep nesting', () => {
    const password = 'demo-unauthorized-123'
    const redact = createRedactor({T3CODE_PASSWORD: password, T3CODE_API_KEY: 'abc', T3_ACP_MCP_CALL: '{"b":[1,{"c":"d"}],"a":"call"}'})
    const escaped = '\\u0064' + password.slice(1)
    for (const [first, second] of [[password, 'different'], ['different', password], [escaped, 'different'], [password, escaped]]) {
      const source = `{"password":"${first}","password":"${second}","message":"ECONNRESET"}`
      const clean = source.replaceAll(password, '[REDACTED]').replaceAll(escaped, '[REDACTED]')
      assert.equal(redactJsonLine(source, redact), clean)
      assert.equal(redact('failed: ' + source), 'failed: ' + clean)
      assert.equal(errors.classifyFailure(redact.forClassify(source)).kind, 'transient')
    }
    assert.equal(redact('{"apiKey":"abc","apiKey":{"nested":["abc"]}}'), '{"apiKey":"[REDACTED]","apiKey":{"nested":["[REDACTED]"]}}')
    const pretty = '{\n  "id": 1.0,\n  "big": 12345678901234567890,\n  "text": "\\u0105\\/",\n  "apiKey" : "abc"\n}'
    assert.equal(redact(pretty), pretty.replace('"abc"', '"[REDACTED]"'))
    assert.equal(redact('call [{ "a": "call", "b": [1, {"c":"d"}] }, 2]'), 'call ["[REDACTED]", 2]')
    const collected = createRedactor({T3CODE_CREDENTIALS: '{"password":"first-secret","password":"last-secret"}'})
    assert.equal(collected('first-secret last-secret'), '[REDACTED] [REDACTED]')

    const nest = (text, depth) => '['.repeat(depth) + text + ']'.repeat(depth)
    for (const depth of [8000, 100000]) {
      const source = nest('{"apiKey":"abc"}', depth), clean = nest('{"apiKey":"[REDACTED]"}', depth)
      // Compare booleans to keep a failure message small.
      assert.ok(redact(source) === clean)
      assert.ok(redactJsonLine(source, redact) === clean)
      assert.equal(errors.classifyFailure(redact.forClassify('ECONNRESET ' + source)).kind, 'transient')
    }
    const deep = createRedactor({T3CODE_CREDENTIALS: nest('"deep-secret"', 8000)})
    assert.equal(deep('failed: deep-secret'), 'failed: [REDACTED]')
    assert.equal(deep(nest(' "deep-secret"', 8000)), '"[REDACTED]"')
    const fields = '{' + '"id":1,'.repeat(200000) + '"apiKey":"abc"}'
    assert.ok(redact(fields) === fields.replace('abc', '[REDACTED]'))
    const wide = '[' + '1,'.repeat(200000) + '"abc"]'
    assert.ok(redact(`{"apiKey":${wide}}`) === `{"apiKey":${wide.replace('abc', '[REDACTED]')}}`)
  })

  test('T3 credential maps keep every value sensitive whatever their field names', () => {
    for (const name of ['apiKeysByName', 'secretsByPath', 'tokens_by_scope', 'passwordsByType', 'apikeysbyname']) {
      const map = {prod: 'Zk81-prod-secret', path: 'path-secret-1', nested: {token: 'nested-secret-1', type: 'oauth-device'}}
      for (const env of [{T3CODE_CREDENTIALS: JSON.stringify({[name]: map})}, {[`T3CODE_${name}`]: JSON.stringify(map)}]) {
        const redact = createRedactor(env)
        assert.equal(redact('Zk81-prod-secret path-secret-1 nested-secret-1 oauth-device'), '[REDACTED] [REDACTED] [REDACTED] oauth-device', name)
      }
      const short = createRedactor({T3CODE_API_KEY: 'abc'})
      assert.equal(short(JSON.stringify({[name]: {type: 'abc'}, other: 'abc'})), JSON.stringify({[name]: {type: '[REDACTED]'}, other: 'abc'}))
    }
    for (const name of ['maxTokensByModel', 'sortedByName'])
      assert.equal(createRedactor({T3_ACP_MCP_CALL: JSON.stringify({[name]: {model: 'ordinary-value'}})})('ordinary-value'), 'ordinary-value', name)
  })

  test('T3 header record labels are never collected as credentials', () => {
    const configured = headers => [{T3_ACP_MCP_CALL: `{"headers":[${headers}]}`}, {T3CODE_AUTH_HEADERS: `[${headers}]`}].map(createRedactor)
    for (const redact of configured('{"key":"rate-limit","name":"X-API-Key","value":"pair-secret-1"}')) {
      assert.equal(redact('rate-limit exceeded: pair-secret-1'), 'rate-limit exceeded: [REDACTED]')
      assert.equal(errors.classifyFailure(redact.forClassify('rate-limit exceeded')).kind, 'quota')
    }
    for (const record of ['{"key":"X-API-Key","name":"X-API-Key","value":"abc"}', '{"key":"X-API-Key","key":"X-API-Key","value":"abc"}',
      '{"value":"abc","key":"X-Pin","name":"X-API-Key"}']) {
      for (const redact of configured(record)) {
        assert.equal(redact('X-API-Key: abc X-Pin: abc'), 'X-API-Key: [REDACTED] X-Pin: [REDACTED]')
        assert.equal(redact(`sent ${record}`), `sent ${record.replace('"abc"', '"[REDACTED]"')}`)
      }
    }
    const environment = createRedactor({T3_ACP_MCP_CALL: '{"env":[{"key":"environment","name":"Environment","value":"prod"}]}'})
    assert.equal(environment('environment prod'), 'environment prod')
    const direct = createRedactor({T3_ACP_MCP_CALL: '{"name":"prod","key":"direct-secret-1"}'})
    assert.equal(direct('prod direct-secret-1'), 'prod [REDACTED]')
  })

  test('T3 credential flags identify the next argument in lists and text', () => {
    for (const secret of ['billing!', 'abc', '4400', 'billing', 'x7Qz9', 'long-secret-1']) {
      const redact = createRedactor({T3CODE_PASSWORD: secret})
      const list = value => JSON.stringify({argv: ['run', '--password', value, '--name', 'abcd'], nested: [['-api-key', value]]})
      assert.equal(redactJsonLine(list(secret), redact), list('[REDACTED]'))
      assert.equal(redact('ECONNRESET ' + list(secret)), 'ECONNRESET ' + list('[REDACTED]'))
      assert.equal(redact(JSON.stringify({message: list(secret)})), JSON.stringify({message: list('[REDACTED]')}))
      assert.equal(errors.classifyFailure(redact.forClassify('ECONNRESET ' + list(secret))).kind, 'transient')
      assert.equal(redact(`spawn ['--password', '${secret}'] tool --password ${secret}`), "spawn ['--password', '[REDACTED]'] tool --password [REDACTED]")
    }
    const ordinary = '{"argv":["--name","abc","--api-key-file","abc","--api-key","--verbose","abc"]}'
    assert.equal(createRedactor({T3CODE_PASSWORD: 'abc'})(ordinary), ordinary)
    const collected = createRedactor({T3_ACP_MCP_CALL: '{"args":["--api-key","listed-secret-1","--token","--verbose"]}'})
    assert.equal(collected('listed-secret-1 --verbose'), '[REDACTED] --verbose')
  })

  test('T3 numeric credentials keep every serialized digit', () => {
    for (const env of [{T3_ACP_MCP_CALL: '{"pin":1234567890123456789,"pin":9876543210987654321}'}, {T3CODE_PINS: '[1234567890123456789,9876543210987654321]'}]) {
      const redact = createRedactor(env)
      for (const pin of ['1234567890123456789', '9876543210987654321']) {
        assert.equal(redact(`pin=${pin} ${pin}`), 'pin=[REDACTED] [REDACTED]')
        assert.equal(redact(`{"pin":${pin},"id":1}`), '{"pin":"[REDACTED]","id":1}')
        assert.equal(redact(`sent {"pin":"${pin}","id":1}`), 'sent {"pin":"[REDACTED]","id":1}')
      }
    }
    const decimal = createRedactor({T3_ACP_MCP_CALL: '{"pin":12.50}'})
    assert.equal(decimal('pin=12.50 pin=12.5 {"pin":12.50,"id":1} version 12.50'), 'pin=[REDACTED] pin=[REDACTED] {"pin":"[REDACTED]","id":1} version 12.50')
  })

  test('T3 redaction reads the original text and leaves unrelated JSON numbers intact', () => {
    const zero = createRedactor({T3CODE_PIN: '000000'})
    for (const text of ['timing: {"elapsed":1.000000}', '{"elapsed":1.000000}', 'took 1.000000s', 'at 12:30:01.000000Z [1.000000] done']) assert.equal(zero(text), text)
    assert.equal(zero('at {"elapsed":1.000000} 000000 {"pin":"000000"}'), 'at {"elapsed":1.000000} [REDACTED] {"pin":"[REDACTED]"}')
    const long = createRedactor({T3CODE_PIN: '1234567'})
    assert.equal(long('timing: {"elapsed":0.1234567,"id":1234567}'), 'timing: {"elapsed":0.1234567,"id":"[REDACTED]"}')
    const spanning = createRedactor({T3CODE_PASSWORD: 'p[123]ss', T3CODE_API_KEY: '[401]'})
    assert.equal(spanning('x {"a":1} p[123]ss key=[401] HTTP [401]'), 'x {"a":1} [REDACTED] key=[REDACTED] HTTP [401]')
    const overlap = createRedactor({T3CODE_PASSWORD: 'X-API-Key', T3CODE_API_KEY: 'abc', T3CODE_TOKEN: 'token-one', T3CODE_SECRET: 'one-two'})
    assert.equal(overlap('X-API-Key: abc token-one-two'), '[REDACTED]: [REDACTED] [REDACTED]')
  })

  test('T3 credential phrases identify short values without hiding status text', () => {
    for (const secret of ['(403)', '401.', 'abc', '4400', 'billing', 'true']) {
      const redact = createRedactor({T3CODE_API_KEY: secret})
      for (const label of ['Incorrect API key provided: ', 'invalid token: ', 'Password supplied was: ', 'the pin is = ', 'X-API-Key: '])
        assert.equal(redact(label + secret), label + '[REDACTED]')
      for (const quote of ['"', "'", '`']) assert.equal(redact(`Invalid API key ${quote}${secret}${quote}`), `Invalid API key ${quote}[REDACTED]${quote}`)
      assert.equal(redact(JSON.stringify({error: `API key provided: ${secret}`})), JSON.stringify({error: 'API key provided: [REDACTED]'}))
      for (const text of [`token request status: ${secret}`, `key limit: ${secret}`, `authentication failed ${secret}`, `monkey provided: ${secret}`])
        assert.equal(redact(text), text)
    }
    const status = createRedactor({T3CODE_API_KEY: '(403)'})
    assert.equal(status('Request failed (403)'), 'Request failed (403)')
  })

  test('T3 longer punctuated credentials are masked anywhere', () => {
    for (const secret of ['abcde!!!!!', 'Tom!!!!!!!', '?!?!?!?!', 'demo-unauthorized!']) {
      const redact = createRedactor({T3CODE_PASSWORD: secret})
      assert.equal(redact(`Rejected ${secret} ${JSON.stringify({note: secret})}`), 'Rejected [REDACTED] {"note":"[REDACTED]"}')
    }
  })

  test('T3 short credentials are masked in escaped and percent-encoded text', () => {
    const quoted = createRedactor({T3CODE_PASSWORD: 'a1"b'})
    assert.equal(quoted('err "a1\\"b" a1"b'), 'err "[REDACTED]" [REDACTED]')
    for (const secret of ['x7Q!9', 'x7Qz9', '000000']) {
      const redact = createRedactor({T3CODE_PASSWORD: secret})
      for (const prefix of ['body=\\n', '\\t', '\\u0020', '%3D', '%20']) assert.equal(redact(prefix + secret), prefix + '[REDACTED]')
    }
    const short = createRedactor({T3CODE_PASSWORD: 'abc', T3CODE_PIN: '4400'})
    assert.equal(short('{\\"pin\\":4400,\\"password\\":\\"abc\\"} a\\npin=4400\\nkey=abc\\n'),
      '{\\"pin\\":[REDACTED],\\"password\\":\\"[REDACTED]\\"} a\\npin=[REDACTED]\\nkey=[REDACTED]\\n')
    for (const secret of ['a1"b', 'back\\slash-secret']) {
      const truncated = value => JSON.stringify(JSON.stringify({password: value, next: 1})).slice(0, -4)
      assert.equal(createRedactor({T3CODE_PASSWORD: secret})(truncated(secret)), truncated('[REDACTED]'))
    }
    const padded = createRedactor({T3CODE_TOKEN: ' padded-secret-1\n'})
    assert.equal(padded('x padded-secret-1 y'), 'x [REDACTED] y')
  })

  test('T3 records with a name, key and value keep real keys secret and descriptors visible', () => {
    const orders = [['name', 'key', 'value'], ['value', 'key', 'name'], ['key', 'value', 'name']]
    for (const [record, secrets, ordinary] of [
      [{name: 'production', key: 'f7X-3Qm8v', value: 42}, ['f7X-3Qm8v'], 'production'],
      [{name: 'prod', key: 'sk-live-abcdef123456', value: 'zzzz-value'}, ['sk-live-abcdef123456', 'zzzz-value'], 'prod'],
      [{name: 'X-Api-Key', key: 'sk-live-abcdef123456', value: 'zzzz-value'}, ['sk-live-abcdef123456', 'zzzz-value'], 'X-Api-Key'],
      [{name: 'X-API-Key', key: 'rate-limit', value: 'pair-secret-1'}, ['pair-secret-1'], 'rate-limit exceeded'],
    ]) for (const order of orders) {
      const ordered = Object.fromEntries(order.map(k => [k, record[k]]))
      for (const env of [{T3CODE_CREDENTIALS: JSON.stringify(ordered)}, {T3CODE_CREDENTIALS: JSON.stringify({credentials: [ordered]})}]) {
        const redact = createRedactor(env)
        for (const secret of secrets) {
          assert.equal(redact(`failed with ${secret}`), 'failed with [REDACTED]')
          assert.equal(redact(JSON.stringify({...ordered, id: 1})).includes(secret), false)
        }
        assert.equal(redact(ordinary), ordinary)
      }
    }
    const plain = createRedactor({T3_ACP_MCP_CALL: JSON.stringify({env: [{key: 'timeout-ms', name: 'Deadline', value: 'soon'}],
      items: [{key: 'region-code', name: 'Region code', value: 'north'}, {name: 'prod', key: 'opaque-words', value: 1}]})})
    assert.equal(plain('timeout-ms region-code opaque-words'), 'timeout-ms region-code [REDACTED]')
  })

  test('T3 argument lists use one parser for attached and separate values', () => {
    const redact = createRedactor({T3_ACP_MCP_CALL: JSON.stringify({args: ['--api-key=Zz9opaque-kv', '--pin=4400', '--token', 'separate-secret', '--name=visible-name'],
      env: ['API_KEY=env-secret-1', 'LOG_FILE=visible-file'], headers: ['X-Api-Key: header-secret-1']})})
    const echo = values => JSON.stringify({argv: ['tool', `--api-key=${values[0]}`, `--pin=${values[1]}`, '--token', values[2]]})
    const clean = echo(Array(3).fill('[REDACTED]')), source = echo(['Zz9opaque-kv', '4400', 'separate-secret'])
    for (const wrap of [text => text, text => 'failed: ' + text, text => JSON.stringify({message: text})])
      assert.equal(redact(wrap(source)), wrap(clean))
    assert.equal(redact('tool --api-key=Zz9opaque-kv --pin=4400 port 4400'), 'tool --api-key=[REDACTED] --pin=[REDACTED] port 4400')
    assert.equal(redact('env-secret-1 header-secret-1 visible-name visible-file'), '[REDACTED] [REDACTED] visible-name visible-file')

    const positional = createRedactor({T3_ACP_MCP_CALL: '{"args":["--token","real-secret-1","--","--api-key","billing account suspended","--pin=plain-text"]}'})
    assert.equal(positional('real-secret-1 billing account suspended plain-text'), '[REDACTED] billing account suspended plain-text')
    assert.equal(errors.classifyFailure(positional.forClassify('billing account suspended')).kind, 'access')
    const short = createRedactor({T3CODE_PASSWORD: 'abc'})
    assert.equal(short('["--","--password","abc"]'), '["--","--password","abc"]')
    const prose = createRedactor({T3_ACP_MCP_CALL: '{"messages":["token: expired while waiting","password reset"]}'})
    assert.equal(prose('expired while waiting'), 'expired while waiting')
  })

  test('T3 credentials that look like diagnostics need a credential label', () => {
    for (const [secret, kind] of [['ECONNRESET!', 'transient'], ['Unauthorized.', 'access'], ['billing!', 'access'], ['"forbidden"', 'access'],
      ['rate limit', 'quota'], ['HTTP 403', 'access'], ['not logged in.', 'access'], ['quota', 'quota']]) {
      const redact = createRedactor({T3CODE_API_KEY: secret})
      const message = `Worker failed: ${secret}`
      assert.equal(redact(message), message)
      assert.equal(errors.classifyFailure(redact.forClassify(message)).kind, kind)
      const labelled = value => `X-API-Key: ${value}\n${JSON.stringify({apiKey: value})}`
      assert.equal(redact(labelled(secret)), labelled('[REDACTED]'))
      assert.equal(errors.classifyFailure(redact.forClassify('worker crashed\n' + labelled(secret))).kind, 'failed')
    }
  })

  test('T3 numbers match by exact value at any precision', () => {
    const pin = '1234567890123456789', near = '1234567890123456788', rounded = '1234567890123456800'
    const redact = createRedactor({T3_ACP_MCP_CALL: `{"pin":${pin},"status":429}`})
    for (const text of [`{"id":${near}}`, `{"pin":${near},"status":429}`, `{"id":${rounded}}`, `id ${near} ${rounded}`]) assert.equal(redact(text), text)
    assert.equal(redact(`{"status":429,"pin":${pin}.0}`), '"[REDACTED]"')
    assert.equal(redact(`{"id":${pin}.0,"b":1}`), '{"id":"[REDACTED]","b":1}')
    assert.equal(redact(`{"pin":${rounded},"b":1} pin=${rounded}`), '{"pin":"[REDACTED]","b":1} pin=[REDACTED]')
    const string = createRedactor({T3CODE_PIN: '12.50', T3CODE_ZERO_PIN: '0000'})
    assert.equal(string('{"pin":12.5,"key":0,"version":12.5}'), '{"pin":"[REDACTED]","key":0,"version":12.5}')
  })

  test('T3 padded and embedded numbers are masked only as whole credentials', () => {
    const padded = createRedactor({T3_ACP_MCP_CALL: '{"pin":1.000000}'})
    const timing = 'took 1.000000s {"elapsed":1.000000}'
    assert.equal(padded(timing), timing)
    assert.equal(padded('pin=1.000000 pin=1 {"pin":1.0,"id":2}'), 'pin=[REDACTED] pin=[REDACTED] {"pin":"[REDACTED]","id":2}')
    for (const env of [{T3CODE_PIN: '1234567'}, {T3_ACP_MCP_CALL: '{"pin":1234567}'}]) {
      const redact = createRedactor(env)
      const ordinary = 'took 0.1234567s id 991234567 12345678 {"elapsed":0.1234567}'
      assert.equal(redact(ordinary), ordinary)
      assert.equal(redact('id1234567, 1234567. {"id":1234567}'), 'id[REDACTED], [REDACTED]. {"id":"[REDACTED]"}')
    }
  })

  test('T3 credential maps accept any dimension but not metadata suffixes or attribution', () => {
    const call = fields => createRedactor({T3_ACP_MCP_CALL: JSON.stringify(fields)})
    for (const name of ['apikeysbyprovider', 'APIKEYSBYENV', 'apiKeysByProvider', 'api_keys_by_tenant', 'tokensByUserName', 'secretsByFilePath', 'apikeysbyprovidername'])
      assert.equal(call({[name]: {prod: 'test-secret-1', name: 'test-secret-2'}})('test-secret-1 test-secret-2'), '[REDACTED] [REDACTED]', name)
    for (const name of ['apiKeysByNamePath', 'apikeysbynamepath', 'apikeysbyproviderpath', 'api_keys_by_provider_file']) {
      assert.equal(call({[name]: '/srv/keyring.json'})('loaded /srv/keyring.json'), 'loaded /srv/keyring.json', name)
      assert.equal(createRedactor({[`T3CODE_${name}`]: '/srv/keyring.json'})('loaded /srv/keyring.json'), 'loaded /srv/keyring.json', name)
    }
    for (const fields of [{passwordChangedBy: {name: 'alice-operator', email: 'alice-mail'}}, {tokenIssuedBy: 'alice-operator alice-mail'},
      {apiKeysByNameMetadata: {prod: 'alice-operator alice-mail'}}, {maxTokensByModel: {opus: 'alice-operator'}}, {monkeysbyname: {a: 'alice-operator'}}])
      assert.equal(call(fields)('alice-operator alice-mail'), 'alice-operator alice-mail', JSON.stringify(fields))
  })

  test('T3 numbered credential names match in every spelling', () => {
    const masked = name => createRedactor({T3_ACP_MCP_CALL: JSON.stringify({[name]: 'ZZ77opaque'})})('x ZZ77opaque') === 'x [REDACTED]'
    for (const [secret, names] of [
      [true, ['api_key2_value', 'apikey2value', 'apiKey2Value', 'APIKEY2VALUE', 'API_KEY_2', 'apikey2']],
      [true, ['oauth2_client_secret', 'oauth2clientsecret', 'OAuth2ClientSecret', 'oauth2clientsecretid']],
      [false, ['api_key2_path', 'apikey2path', 'apiKey2Path', 'APIKEY2PATH']],
      [false, ['monkey2value', 'base64', 'sha256sum', 'x509name', 'key2id', 'maxtokens2']],
    ]) for (const name of names) assert.equal(masked(name), secret, name)
  })

  test('T3 truncated diagnostics decode escapes before checking labels and boundaries', () => {
    const redact = createRedactor({T3CODE_PASSWORD: 'abc', T3CODE_PIN: '4400', T3CODE_API_KEY: 'x7Qz9', T3CODE_TOKEN: 'long "quoted" secret'})
    for (const space of ['\t', ' ', '\u00a0', '\u2003', '']) for (const [name, secret] of [['X-API-Key', 'abc'], ['pin', '4400'], ['pin', 'x7Qz9']]) {
      const message = value => ({message: `failed\n${name}:${space}${value}\n"${name}"${space}=${space}"${value}"\tport:${space}4400`, id: 12})
      const once = value => JSON.stringify(message(value)).slice(0, -1)
      const twice = value => JSON.stringify({text: JSON.stringify(message(value))}).slice(0, -1)
      const ascii = value => once(value).replace(/[\u0080-\uffff]/g, c => '\\u' + c.charCodeAt(0).toString(16).padStart(4, '0'))
      for (const truncated of [once, twice, ascii]) assert.equal(redact(truncated(secret)), truncated('[REDACTED]'))
    }
    // An escape is a boundary only when the character it stands for is one.
    for (const text of ['job=Ax7Qz9', 'job=%41x7Qz9', 'job=\\u0041x7Qz9', 'x7Qz9%41', 'x7Qz9\\u0041', 'x7Qz9%5F']) assert.equal(redact(text), text)
    for (const [left, right] of [['%3D', '%26'], ['\\n', '\\n'], ['\\u0020', '\\u0020'], ['%20', ''], ['\\\\n', '\\\\"'], ['%C3%97', '%E2%80%93'], ['C:\\dir\\', '\\dir'], ['%253D', '%2526']])
      assert.equal(redact(left + 'x7Qz9' + right), left + '[REDACTED]' + right)
    assert.equal(redact('q=long%20%22quoted%22%20secret&b=1 pin%3D4400'), 'q=[REDACTED]&b=1 pin%3D[REDACTED]')
    assert.equal(redact('%2541x7Qz9 password%253Dabc%2526'), '%2541x7Qz9 password%253D[REDACTED]%2526')
    assert.equal(redact('100% \\d %zz \\u12 %ff port=4400'), '100% \\d %zz \\u12 %ff port=4400')
  })

  test('T3 credential phrases need no quotes after an assignment verb', () => {
    for (const secret of ['abc', 'billing', '4400', '401.']) {
      const redact = createRedactor({T3CODE_PASSWORD: secret})
      for (const [before, after] of [['Your password is ', ''], ['Password was ', ' yesterday'], ['password is now ', ', ok'], ['API key set to ', '\nECONNRESET'],
        ["{'password' => '", "'}"], ['The PIN provided is ', '\nECONNRESET'], ['"password is ', '"']])
        assert.equal(redact(before + secret + after), before + '[REDACTED]' + after)
      assert.equal(errors.classifyFailure(redact.forClassify(`Password is ${secret}\nECONNRESET`)).kind, 'transient')
      for (const text of [`auth status is ${secret}`, `token usage was ${secret}`, `tokens used ${secret}`, `monkey is ${secret}`, `password is ${secret}def`, `key was reset, port ${secret}`])
        assert.equal(redact(text), text)
    }
    assert.equal(createRedactor({T3CODE_PASSWORD: 'abc'})('Your password is abc.'), 'Your password is [REDACTED].')
  })

  test('T3 redaction stays fast on very long names and words', () => {
    const redact = createRedactor({T3CODE_API_KEY: 'abc'})
    const started = performance.now()
    for (const name of ['by'.repeat(50000), 'keyby'.repeat(20000), 'a-'.repeat(50000)]) {
      const source = JSON.stringify({[name]: 'abc', [name + 'apikeysbyprovider']: {prod: 'abc'}, text: name})
      assert.ok(redact(source).endsWith('{"prod":"[REDACTED]"},' + JSON.stringify({text: name}).slice(1)))
    }
    // Quadratic scans took many seconds here.
    assert.ok(performance.now() - started < 3000)
  })

  test('T3 credential maps depend on their structure rather than their dimension', () => {
    const collects = (name, value) => createRedactor({T3_ACP_MCP_CALL: JSON.stringify({[name]: value})})('x opaque-value-1') === 'x [REDACTED]'
    const heads = ['apiKeys', 'secretValues', 'tokenMap', 'secretsStore', 'secretsGrouped', 'passwords']
    const dimensions = ['Name', 'AuthScheme', 'ServiceLevel', 'Path', 'Provider', 'FileFormat', 'UserName', 'ServerPort']
    for (const head of heads) for (const dimension of dimensions) {
      const camel = `${head}By${dimension}`, snake = camel.replace(/[A-Z]/g, c => '_' + c.toLowerCase())
      for (const name of [camel, snake, camel.toLowerCase()]) {
        assert.equal(collects(name, {prod: 'opaque-value-1'}), true, name)
        assert.equal(collects(name, [{type: 'opaque-value-1', secret: 'opaque-value-1'}]), true, name)
      }
    }
    for (const name of ['apiKeysByNameMetadata', 'maxTokensByModel', 'tokenCountByModel', 'secretNamesByScope', 'apiKeyIdsByOwner', 'sortedByName'])
      assert.equal(collects(name, {prod: 'opaque-value-1'}), false, name)
    for (const attribution of ['Changed', 'Updated', 'Created', 'Rotated']) assert.equal(collects(`secret${attribution}ByName`, {name: 'opaque-value-1'}), false)
  })

  test('T3 mixed records tell descriptors from credentials by their words and context', () => {
    const configured = (name, key, list) => {
      const record = {name, key, value: 'pair-secret-777'}
      return [record, {value: record.value, key, name}].map(fields => createRedactor({T3CODE_CREDENTIALS: JSON.stringify(list ? {[list]: [fields]} : fields)}))
    }
    const visible = (redact, text) => redact(`sent ${text}`) === `sent ${text}` && redact(JSON.stringify({note: text, id: 1})).includes(text)
    for (const name of ['X-API-Key', 'request', 'production']) {
      for (const key of ['opal-cascade-copper', 'f7X-3Qm8v', 'opal-secret-copper', 'sk-secret-ab12cd34'])
        for (const redact of configured(name, key)) assert.deepEqual([visible(redact, key), visible(redact, 'pair-secret-777')], [false, false], key)
      for (const key of ['X-API-Key-2', 'API_KEY_2_VALUE', 'rate-limit', 'X-Acme-Token', 'content-type', 'x-request-id', 'header-record-id'])
        for (const redact of configured(name, key)) assert.deepEqual([visible(redact, key), visible(redact, 'pair-secret-777')], [true, false], key)
      for (const redact of configured(name, 'opal-cascade', 'headers')) assert.equal(visible(redact, 'opal-cascade'), true)
      for (const redact of configured(name, 'f7X-3Qm8v', 'headers')) assert.equal(visible(redact, 'f7X-3Qm8v'), false)
    }
    const numbered = createRedactor({T3_ACP_MCP_CALL: '{"headers":[{"name":"request","key":"X-API-Key-2","value":"synthetic-f499"}]}'})
    assert.equal(numbered('X-API-Key-2: synthetic-f499'), 'X-API-Key-2: [REDACTED]')
  })

  test('T3 credentials equal to any failure message keep its classification', () => {
    const messages = ['Retry-After: 30', 'HTTP 429 Too Many Requests', 'authentication failed', 'HTTP/1.1 401 Unauthorized', 'status code: 503', 'invalid API key',
      'api key', 'logged in', 'usage limit reached', 'You are out of credits.', 'rate_limit', 'request timed out', 'Service temporarily unavailable', 'read ECONNRESET?']
    for (const secret of messages) for (const env of [{T3CODE_PASSWORD: secret}, {T3_ACP_MCP_CALL: JSON.stringify({args: ['--password=' + secret]})}]) {
      const redact = createRedactor(env)
      for (const message of [...messages, ...messages.map(text => `${text}\nRetry-After: 7`)].filter(text => !/read/.test(secret) || !text.includes(secret))) {
        assert.equal(redact(message), message)
        assert.deepEqual(errors.classifyFailure(redact.forClassify(message)), errors.classifyFailure(message))
      }
      assert.equal(redact(`ECONNRESET password="${secret}"`), 'ECONNRESET password="[REDACTED]"')
      assert.equal(errors.classifyFailure(redact.forClassify(`worker crashed ${JSON.stringify({password: secret})}`)).kind, 'failed')
    }
    for (const secret of ['demo-unauthorized-123', 'unauthorized-123', 'billing-prod-key', 'correct billing horse'])
      assert.equal(createRedactor({T3CODE_PASSWORD: secret})(`x ${secret} y`), 'x [REDACTED] y')
  })

  test('T3 numbers in text match JSON numbers by exact value', () => {
    const same = {1234567: ['1234567', '1234567.0', '1.234567e6', '12345670E-1'], 429: ['429', '429.0', '4.29e2'], '-1234567': ['-1234567', '-1234567.00'], '12.5': ['12.5', '12.50', '125e-1']}
    const other = ['1234567.9', '1234567e4', '1234567e2', '1234567.89', '11234567', '12345678', '0.1234567', '1.1234567.2', '-1234567.5', '429.01', '4290', '12.55']
    for (const [secret, spellings] of Object.entries(same)) for (const env of [{T3CODE_PIN: secret}, {T3_ACP_MCP_CALL: `{"pin":${secret}}`}]) {
      const redact = createRedactor(env), long = secret.length > 5
      for (const number of [...spellings, ...other, ...Object.values(same).flat().filter(n => !spellings.includes(n))]) {
        const equal = spellings.includes(number), shown = masked => masked ? '[REDACTED]' : number
        assert.equal(redact(`took ${number}, then ${number}.`), `took ${shown(equal && long)}, then ${shown(equal && long)}.`, `${secret} ${number}`)
        assert.equal(redact(`pin=${number} ECONNRESET`), `pin=${shown(equal)} ECONNRESET`, `${secret} ${number}`)
        assert.equal(redact(`x {"pin":${number.replace(/^1\.1234567\.2$/, '1')},"id":1}`).includes('REDACTED'), equal)
      }
    }
    const contextual = createRedactor({T3CODE_PIN: '429'})
    assert.equal(errors.classifyFailure(contextual.forClassify('ECONNRESET pin=429.0')).kind, 'transient')
    assert.equal(createRedactor({T3CODE_PIN: '1234567'})('id-1234567 5-1234567 (1234567)'), 'id-[REDACTED] 5-[REDACTED] ([REDACTED])')
  })

  test('T3 text decodes nested JSON and percent escapes in any order', () => {
    const json = text => JSON.stringify(text).slice(1, -1), percent = encodeURIComponent
    const unicode = text => text.replace(/[^]/g, c => '\\u' + c.charCodeAt(0).toString(16).padStart(4, '0'))
    const layers = [json, percent, unicode]
    const chains = [[], ...layers.map(a => [a]), ...layers.flatMap(a => layers.map(b => [a, b])),
      ...[json, percent].flatMap(a => [json, percent].flatMap(b => [json, percent].map(c => [a, b, c])))]
    for (const chain of chains) {
      const encode = text => chain.reduce((value, layer) => layer(value), text)
      const short = createRedactor({T3CODE_PASSWORD: 'abc'}), bounded = createRedactor({T3CODE_API_KEY: 'x7Qz9'})
      for (const source of ['password="abc"', '{"password":"abc","cut', 'password=abc\nport'])
        assert.equal(short(encode(source)).includes(encode('abc')), false, encode(source))
      assert.match(bounded(encode('job="x7Qz9" next')), /\[REDACTED\]/)
      for (const ordinary of ['job=x7Qz9A', 'job=Ax7Qz9', 'job=x7Qz9_1']) assert.equal(bounded(encode(ordinary)), encode(ordinary))
    }
    const redact = createRedactor({T3CODE_PASSWORD: 'abc', T3CODE_API_KEY: 'x7Qz9'})
    assert.equal(redact('password%5Cu003dabc password%3D%22%5Cu0061bc%22'), 'password%5Cu003d[REDACTED] password%3D%22[REDACTED]%22')
    assert.equal(redact('job=x7Qz9%5Cu0041 job=%5Cu0041x7Qz9'), 'job=x7Qz9%5Cu0041 job=%5Cu0041x7Qz9')
  })

  test('T3 truncated JSON keeps the credential context of every received field', () => {
    const env = {T3CODE_AUTH_HEADERS: '[{"name":"X-API-Key","key":"rate-limit","value":"abc"}]', T3CODE_PASSWORD: 'billing', T3CODE_PIN: '4400'}
    const redact = createRedactor(env)
    const source = value => JSON.stringify({note: 'abc 4400 billing \u0105', headers: [{key: 'rate-limit', value: value('abc'), name: 'X-API-Key'}, {name: 'X-API-Key', key: 'rate-limit', value: value('abc')}],
      argv: ['tool', '--password', value('billing'), '--port', '4400'], pin: value(4400), port: 4400, tokens: [value('abc')], nested: JSON.stringify({password: value('billing'), scope: 'abc'}), end: true})
    const original = source(value => value), clean = source(() => '[REDACTED]')
    assert.equal(redact(original), clean)
    // Cut at every position: no credential that a complete echo masks may appear.
    const secretStarts = [...original.matchAll(/"value":"(?=abc)|--password","(?=billing)|"pin":(?=4400)|"tokens":\["(?=abc)|password\\":\\"(?=billing)/g)].map(match => match.index + match[0].length)
    assert.equal(secretStarts.length, 6)
    for (let end = 2; end <= original.length; end++) for (const wrap of [text => text, text => 'failed: ' + text, text => text + ' ...[truncated]', text => JSON.stringify({log: text}).slice(0, -2)]) {
      const cutText = original.slice(0, end), result = redact(wrap(cutText))
      const expected = secretStarts.filter(start => start < end).length
      assert.equal(result.split('[REDACTED]').length - 1, expected, result)
      assert.ok(result.includes('note'.slice(0, Math.max(0, end - 2))))
      if (end > 30) assert.ok(result.includes('abc 4400 billing \u0105'))
    }
    assert.equal(redact('{"headers":[{"name":"X-API-Key","key":"rate-limit","value":"abc","id":1}],"more":'), '{"headers":[{"name":"X-API-Key","key":"rate-limit","value":"[REDACTED]","id":1}],"more":')
    assert.equal(redact('[12 files] {"port":4400} [2026-01-01 {"pin":4400} x'), '[12 files] {"port":4400} [2026-01-01 {"pin":"[REDACTED]"} x')
    // Escapes outside a credential stay as written.
    const escaped = '{"message":"\\u0105 \\/ X-API-Key: abc\\n","id":1'
    assert.equal(redact(escaped + '}'), escaped.replace('abc', '[REDACTED]') + '}')
    assert.equal(redact(escaped), escaped.replace('abc', '[REDACTED]'))
  })

  test('T3 option terminators apply to every form of an argument list', () => {
    const redact = createRedactor({T3_ACP_MCP_CALL: '{"args":["--pin=4400","--password","abc"]}'})
    const forms = [argv => JSON.stringify({argv}), argv => 'failed: ' + JSON.stringify({argv}), argv => JSON.stringify({argv}).slice(0, -1), argv => JSON.stringify({log: JSON.stringify({argv})}),
      argv => argv.join(' '), argv => `[ ${argv.map(arg => `'${arg}'`).join(', ')} ]`]
    const masked = argv => argv.map(arg => arg.replace(/4400|abc/, '[REDACTED]'))
    for (const options of [['--pin=4400'], ['--password', 'abc'], ['--password=abc', '--pin', '4400']]) for (const form of forms) {
      for (const lead of [['tool'], ['tool', '--verbose'], ['kubectl', 'exec', '--', 'tool']]) {
        assert.equal(redact(form([...lead, ...options])), form([...lead, ...masked(options)]))
        assert.equal(redact(form([...lead, ...options, '--', ...options])), form([...lead, ...masked(options), '--', ...options]))
      }
    }
    assert.equal(redact('{"argv":["sh","--","-c","tool --password=abc"]}'), '{"argv":["sh","--","-c","tool --password=[REDACTED]"]}')
    assert.equal(redact('failed -- tool --password abc'), 'failed -- tool --password [REDACTED]')
    const wrapped = createRedactor({T3_ACP_MCP_CALL: '{"args":["exec","--","tool","--api-key","wrapped-secret-1"]}'})
    assert.equal(wrapped('x wrapped-secret-1'), 'x [REDACTED]')
  })

  test('T3 receipts and JSONL handle reordered pairs, nested containers and metadata identically', () => {
    const redact = createRedactor({
      T3CODE_CREDENTIALS: JSON.stringify({headers: {'X-Custom': 'custom-secret'}, settings: [
        {key: 'scope', value: 'read'}, {key: 'type', value: 'Bearer'}, {name: 'X-Pin', value: 4400},
      ]}),
      T3CODE_ZERO_PIN: '0000',
    })
    assert.equal(redact('custom-secret already Bearer port=4400'), '[REDACTED] already Bearer port=4400')
    const data = {headers: [{value: 4400, name: 'X-Pin'}], credentials: [{key: 'port', value: 4400}],
      port: 4400, pin: 0, password: '0000', detail: 'closing brace } and quote "'}
    const json = JSON.stringify(data)
    const masked = JSON.stringify({...data, headers: [{value: '[REDACTED]', name: 'X-Pin'}], password: '[REDACTED]'})
    assert.equal(redactJsonLine(json, redact), masked)
    assert.equal(redact(`connection failed: ${json} retry: ${json}`), `connection failed: ${masked} retry: ${masked}`)
    assert.equal(redact('[warn: {"Value":4400,"Name":"X-Pin"}]'), '[warn: {"Value":"[REDACTED]","Name":"X-Pin"}]')
    assert.equal(redactJsonLine(JSON.stringify({message: json}), redact), JSON.stringify({message: masked}))
  })

  test('T3 redaction distinguishes credentials from metadata and ordinary text', () => {
    const redact = createRedactor({T3_ACP_MCP_AUTHORIZATION: 'tok-xyz-999', T3CODE_PASSWORD: '123456789', T3CODE_API_KEY: 'abc',
      T3CODE_SHORT_KEY: 'E', T3CODE_PIN: '1', T3CODE_ZERO_PIN: '0000', T3CODE_PINNED_BRANCH: 'main',
      T3CODE_FILE_ENCRYPTION_KEY: 'enc-key-555', T3CODE_CREDENTIALS: '{"type":"oauth","scope":"read","token":"cred-tok-998"}',
      T3CODE_AUTH_ENABLED: '1', T3CODE_MAX_TOKENS: '8192', T3CODE_AUTH_MODE: 'type',
      T3CODE_DESKTOP_WS_URL: 'ws://user:a+b%3Dc@127.0.0.1:1234/?access_token=ws-tok-555&%74oken=Bb%2Bc%3D%3D&auth=1',
      T3CODE_REL_URL: '/rpc?token=rel-tok-111', T3CODE_FRAG_URL: 'http://host/#/pair?token=frag+tok%3D222',
      T3CODE_USER_URL: 'https://user-tok-333@example.invalid/',
      T3_ACP_MCP_HEADERS: 'Authorization: Basic hdr-basic-666\nX-API-Key: hdr-key-667\nX-Apikey: hdr-fused-668',
      T3_ACP_MCP_CALL: JSON.stringify({
        token: 'dummy-synthetic-777', branchToken: 'br-tok-779', tokens: ['arr-tok-888'],
        credentials: {type: 'Bearer', scope: 'read', port: 4400, value: 'nested-999'},
        headers: [{name: 'X-API-Key', value: 'pair-101'}, {key: 'X-Pin', value: 4400}, {key: 'id', value: '5'}],
        maxTokens: 4096, author: 'main',
      })})
    for (const secret of ['tok-xyz-999', '123456789', 'enc-key-555', 'ws-tok-555', 'Bb+c==', 'a+b=c', 'hdr-basic-666',
      'hdr-key-667', 'hdr-fused-668', 'rel-tok-111', 'frag+tok=222', 'frag tok=222', 'user-tok-333', 'br-tok-779',
      'arr-tok-888', 'nested-999', 'cred-tok-998', 'pair-101'])
      assert.equal(redact(secret), '[REDACTED]', secret)
    const ordinary = 'REVIEW OUTCOME: findings\na.mjs:112 HTTP 401 HTTP 429 type domain 4096 8192 Bearer already port=4400 oauth invalid api key X-Pin a b=c'
    assert.equal(redact(ordinary), ordinary)
    assert.equal(redact('key=abc pin=1 pin=4400 X-API-Key: E\nAuthorization: Bearer abc'),
      'key=[REDACTED] pin=[REDACTED] pin=[REDACTED] X-API-Key: [REDACTED]\nAuthorization: Bearer [REDACTED]')
    const unrelated = 'E abc key=abcd pin=112 author=abc pin_count=1'
    assert.equal(redact(unrelated), unrelated)
    assert.equal(redact('error: {"scope":"read","token":"dummy-synthetic-777","APIKey":"E"}'),
      'error: {"scope":"read","token":"[REDACTED]","APIKey":"[REDACTED]"}')
    const sample = {type: 'result', is_error: true, exitCode: 0, port: 4400, pin: 4400, otherNum: 123456789, pw: '0000', apiKey: 'E',
      headers: [{name: 'X-Pin', value: 4400}, {key: 'X-Pin', value: 4400}, {key: 'X-API-Key', value: 'abc'}, {key: 'id', value: 'E'}],
      'tok-xyz-999': {apiKey: 'abc'}}
    const redactedJson = JSON.parse(redactJsonLine(JSON.stringify(sample), redact))
    assert.equal(redactedJson.is_error, true)
    assert.equal(redactedJson.exitCode, 0)
    assert.equal(redactedJson.port, 4400)
    assert.equal(redactedJson.pin, '[REDACTED]')
    assert.equal(redactedJson.otherNum, '[REDACTED]')
    assert.equal(redactedJson.pw, '[REDACTED]')
    assert.equal(redactedJson.apiKey, '[REDACTED]')
    assert.deepEqual(redactedJson.headers.map(h => h.value), ['[REDACTED]', '[REDACTED]', '[REDACTED]', 'E'])
    assert.equal(redactedJson['[REDACTED]'].apiKey, '[REDACTED]')
    assert.equal(redactedJson['tok-xyz-999'], undefined)
  })

  test('T3 redaction preserves failure classification, receipts and logs', async () => {
    // Failure classification ignores short/keyword secrets while redacting word-bearing secrets that would hijack failureKind.
    const authRetry = await run('claude', {}, {error: 'HTTP 401\nRetry-After: 7'}, {T3_ACP_MCP_AUTHORIZATION: '401'})
    assert.equal(authRetry.receipt.failureKind, 'access')
    assert.match(authRetry.receipt.error, /HTTP 401/)
    const keywordSecret = await run('claude', {}, {error: 'authentication failed\nRetry-After: 7'}, {T3CODE_API_KEY: 'auth'})
    assert.equal(keywordSecret.receipt.failureKind, 'access')
    assert.match(keywordSecret.receipt.error, /authentication failed/)
    const billingKey = await run('claude', {}, {error: 'ECONNRESET\nX-API-Key: billing'}, {T3CODE_API_KEY: 'billing'})
    assert.equal(billingKey.receipt.failureKind, 'transient')
    assert.doesNotMatch(billingKey.receipt.error + readFileSync(billingKey.receipt.diagnosticLog, 'utf8'), /billing/)
    const realBilling = createRedactor({T3CODE_API_KEY: 'billing'})
    assert.equal(errors.classifyFailure(realBilling.forClassify('billing error\nkey=billing')).kind, 'access')
    const wordSecret = await run('claude', {}, {error: 'ECONNRESET: demo-unauthorized-123'}, {T3CODE_PASSWORD: 'demo-unauthorized-123'})
    assert.equal(wordSecret.receipt.failureKind, 'transient')
    assert.doesNotMatch(wordSecret.receipt.error, /demo-unauthorized-123/)

    // JSON-escaped secrets (quotes and backslashes) are redacted inside valid JSONL diagnostics and failure receipts.
    const jsonSecret = '{"token":"dummy\\synthetic-777"}'
    const jsonFailed = await run('claude', {}, {error: `MCP failed: ${jsonSecret}`},
      {T3_ACP_MCP_CALL: jsonSecret, T3CODE_FLAG: 'true'})
    assert.equal(jsonFailed.receipt.status, 'failed')
    const diagLines = readFileSync(jsonFailed.receipt.diagnosticLog, 'utf8').trim().split('\n')
    for (const line of diagLines) assert.doesNotThrow(() => JSON.parse(line))
    const combinedDiag = diagLines.join('\n')
    assert.doesNotMatch(combinedDiag + JSON.stringify(jsonFailed.receipt) + jsonFailed.messages.join('\n'), /dummy/)
    assert.match(jsonFailed.receipt.error, /\[REDACTED\]/)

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
