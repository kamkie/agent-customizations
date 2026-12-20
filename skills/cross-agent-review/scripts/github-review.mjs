import {execFileSync} from 'node:child_process'
import {sign} from 'node:crypto'
import {readFileSync} from 'node:fs'
import {homedir} from 'node:os'
import {join, isAbsolute} from 'node:path'

const configFile = join(homedir(), '.cross-agent-review', 'github.json')
const normalized = text => text.replace(/\r\n/g, '\n').trim()
const encode = value => Buffer.from(JSON.stringify(value)).toString('base64url')

export function configuredFor(url, pr, config = JSON.parse(readFileSync(configFile, 'utf8'))) {
  const match = /^https:\/\/github\.com\/([\w.-]+\/[\w.-]+)\/pull\/(\d+)$/.exec(url)
  if (!Array.isArray(config?.repositories) || config.repositories.some(r => typeof r !== 'string'))
    throw Error('Expected repositories as an array of owner/repository strings in github.json')
  if (!match || Number(match[2]) !== pr ||
      !config.repositories.some(r => r.toLowerCase() === match[1].toLowerCase()))
    throw Error('PR outside the configured GitHub App repositories')
  return {repo:match[1], config}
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

export async function publishReview(state, {repo,config}, event, summary, request = api, authenticate = appJwt) {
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
  const jwt = authenticate(config)
  const installation = await request(jwt, '/repos/' + repo + '/installation')
  if (installation.app_slug !== config.slug || !config.slug) throw Error('Unexpected reviewer App')
  const {token} = await request(jwt, '/app/installations/' + installation.id + '/access_tokens',
    {repositories:[repo.split('/')[1]], permissions:{pull_requests:'write'}})
  const path = '/repos/' + repo + '/pulls/' + pr
  const bot = config.slug + '[bot]'
  const body = 'Cross-agent review · round ' + round.round + ' · ' + round.base + '..' + head + '\n\n' + normalized(summary)
  let previous
  for (let page = 1; ; page++) {
    const reviews = await request(token, path + '/reviews?per_page=100&page=' + page)
    for (const review of reviews) {
      if (review.user?.login === bot && review.state !== 'PENDING' &&
          (event === 'COMMENT' || review.state !== 'COMMENTED')) previous = review
    }
    if (reviews.length < 100) break
  }
  const checkHead = async () => {
    const pull = await request(token, path)
    if (pull.state !== 'open' || pull.head.sha !== head) throw Error('PR closed or moved. Inspect live reviews')
  }
  await checkHead()
  if (previous?.commit_id === head && previous.state === expected && normalized(previous.body ?? '') === body)
    return {url:previous.html_url, state:expected, reused:true}
  const review = await request(token, path + '/reviews', {commit_id:head, event, body})
  if (review.user.login !== bot || review.commit_id !== head || review.state !== expected)
    throw Error('Unexpected publication result. Inspect live reviews')
  await checkHead()
  return {url:review.html_url, state:review.state, head}
}
