import {execFileSync} from 'node:child_process'
import {sign} from 'node:crypto'
import {readFileSync} from 'node:fs'
import {homedir} from 'node:os'
import {join, isAbsolute} from 'node:path'

const configFile = join(homedir(), '.cross-agent-review', 'github.json')
const normalized = text => text.replace(/\r\n/g, '\n').trim()
const encode = value => Buffer.from(JSON.stringify(value)).toString('base64url')

export function readAppConfig(read = readFileSync) {
  try {
    return JSON.parse(read(configFile,'utf8').replace(/^\uFEFF/,''))
  } catch (error) {
    const reason = error instanceof SyntaxError ? 'Invalid JSON in' : 'Cannot read'
    throw Error(reason + ' ~/.cross-agent-review/github.json. Check the workstation GitHub App configuration')
  }
}

export function configuredRepository(repo, config = readAppConfig()) {
  if (!Array.isArray(config?.repositories) || config.repositories.some(r => typeof r !== 'string'))
    throw Error('Expected repositories as an array of owner/repository strings in github.json')
  if (!/^[\w-]+\/[\w.-]+$/.test(repo) || ['.','..'].includes(repo.split('/')[1]) ||
      !config.repositories.some(r => [repo.toLowerCase(),repo.split('/')[0].toLowerCase() + '/*'].includes(r.toLowerCase())))
    throw Error('PR outside the configured GitHub App repositories')
  return {repo, config}
}

export function configuredFor(url, pr, config) {
  const match = /^https:\/\/github\.com\/([\w.-]+\/[\w.-]+)\/pull\/(\d+)$/.exec(url)
  if (!match || Number(match[2]) !== pr) throw Error('PR outside the configured GitHub App repositories')
  return configuredRepository(match[1], config)
}

function decryptKey(protectedKey) {
  try {
    return execFileSync('pwsh', ['-NoProfile','-NonInteractive','-Command',
      '$ErrorActionPreference="Stop"; [Console]::Write([Net.NetworkCredential]::new("",(ConvertTo-SecureString ([Console]::In.ReadToEnd()))).Password)'],
      {input:protectedKey, stdio:['pipe','pipe','ignore']})
  } catch (error) {
    if (error.code === 'ENOENT') throw Error('PowerShell 7 (pwsh) is required to decrypt protectedKey')
    throw Error('Cannot decrypt protectedKey. Check the original Windows user, machine and protectedKey configuration')
  }
}

function appJwt({clientId, keyFile, protectedKey}) {
  if (!clientId || !(protectedKey || (keyFile && isAbsolute(keyFile)))) throw Error('Invalid App configuration')
  const key = protectedKey ? decryptKey(protectedKey) : readFileSync(keyFile)
  const now = Math.floor(Date.now()/1000)
  const data = encode({alg:'RS256',typ:'JWT'}) + '.' + encode({iat:now-60,exp:now+540,iss:clientId})
  return data + '.' + sign('RSA-SHA256', Buffer.from(data), key).toString('base64url')
}

async function api(token, path, body) {
  const response = await fetch('https://api.github.com' + path, {
    method:body ? 'POST' : 'GET', redirect:'error', signal:AbortSignal.timeout(30000),
    headers:{Authorization:'Bearer ' + token, 'Content-Type':'application/json', 'User-Agent':'cross-agent-review'},
    body:JSON.stringify(body)
  })
  if (!response.ok) throw Error('GitHub ' + response.status + ' on ' + path + ' (request ' +
    response.headers.get('x-github-request-id') + ')')
  return response.json()
}

export async function appClient({repo,config,operation}, request = api, authenticate = appJwt) {
  const jwt = authenticate(config)
  const installation = await request(jwt, '/repos/' + repo + '/installation')
  if (installation.app_slug !== config.slug || !config.slug) throw Error('Unexpected reviewer App')
  const permissions = {pull_requests:'write'}
  const contents = installation.permissions?.contents
  if (operation === 'draft' && ['read','write'].includes(contents)) permissions.contents = 'read'
  if (operation === 'ready' && contents === 'write') permissions.contents = 'write'
  const {token} = await request(jwt, '/app/installations/' + installation.id + '/access_tokens',
    {repositories:[repo.split('/')[1]], permissions})
  return {bot:config.slug + '[bot]', contents:permissions.contents, call:(path,body) => request(token,path,body)}
}

export async function publishReview(state, target, event, summary, request = api, authenticate = appJwt) {
  const {head,pr,history} = state
  const round = history.at(-1)
  const outcomes = {APPROVE:'APPROVED',REQUEST_CHANGES:'CHANGES_REQUESTED',COMMENT:'COMMENTED'}
  const expected = outcomes[event]
  if (!Object.hasOwn(outcomes,event) || !summary.trim() ||
      round?.head !== head || !round.slots[0]?.result || state.pending)
    throw Error('Require a completed round, review summary and valid --event')
  if (event === 'APPROVE' && (state.phase !== 'closed' || state.open.length))
    throw Error('Approval requires closed triage')
  if (event === 'REQUEST_CHANGES' && state.phase === 'closed') throw Error('Triage already closed')
  const {bot,call} = await appClient(target,request,authenticate)
  const path = '/repos/' + target.repo + '/pulls/' + pr
  const body = 'Cross-agent review · round ' + round.round + ' · ' + round.base + '..' + head + '\n\n' + normalized(summary)
  let previous
  for (let page = 1; ; page++) {
    const reviews = await call(path + '/reviews?per_page=100&page=' + page)
    for (const review of reviews) {
      if (review.user?.login === bot && review.state !== 'PENDING' &&
          (event === 'COMMENT' || review.state !== 'COMMENTED')) previous = review
    }
    if (reviews.length < 100) break
  }
  const checkHead = async () => {
    const pull = await call(path)
    if (pull.user?.login === bot && event !== 'COMMENT') throw Error('App authored this PR. Publish COMMENT for the owner to review')
    if (pull.state !== 'open' || pull.head.sha !== head) throw Error('PR closed or moved. Inspect live reviews')
  }
  await checkHead()
  if (previous?.commit_id === head && previous.state === expected && normalized(previous.body ?? '') === body)
    return {url:previous.html_url, state:expected, reused:true}
  const review = await call(path + '/reviews', {commit_id:head, event, body})
  if (review.user.login !== bot || review.commit_id !== head || review.state !== expected)
    throw Error('Unexpected publication result. Inspect live reviews')
  await checkHead()
  return {url:review.html_url, state:review.state, head}
}
