import {execFileSync} from 'node:child_process'
import {readFileSync} from 'node:fs'
import {resolve} from 'node:path'
import {parseArgs} from 'node:util'
import {pathToFileURL} from 'node:url'
import {appClient,configuredRepository} from './github-review.mjs'

function lookup(path) {
  return JSON.parse(execFileSync('gh',['api','--hostname','github.com','repos/' + path]))
}

export function validateArgs({repo,base,head,title,file,ready,'head-repo':source}) {
  const invalid = ready !== undefined
    ? !/^[1-9]\d*$/.test(ready) || [base,head,title,file,source].some(v=>v !== undefined)
    : !base || !head || !title?.trim() || !file?.trim()
  if (!repo?.trim() || invalid)
    throw Error('Supply --repo OWNER/PROJECT with either --ready NUMBER or --base BRANCH --head BRANCH --title TITLE --file BODY')
}

export async function authorPull(target, {base,head,title,body,sha,ready,'head-repo':source}, client = appClient, read = lookup) {
  const {repo} = target
  validateArgs({repo,base,head,title,file:body,ready,'head-repo':source})
  const {bot,call,contents} = await client({...target,operation:ready ? 'ready' : 'draft'})
  const grantHint = level => contents === level || contents === 'write' ? '' :
    ' Check Contents ' + level + ' for the GitHub App on ' + repo + ' and accept any pending installation update.'
  const path = '/repos/' + repo + '/pulls'
  function verify(pull) {
    if (pull.user.login !== bot || pull.state !== 'open' || pull.head.sha !== sha ||
        pull.base.repo.full_name.toLowerCase() !== repo.toLowerCase())
      throw Error('Unexpected author, repository, PR state or head. Inspect ' + pull.html_url)
  }
  if (ready) {
    const pull = await call(path + '/' + ready)
    verify(pull)
    if (pull.draft) {
      const result = await call('/graphql', {
        query:'mutation($id:ID!){markPullRequestReadyForReview(input:{pullRequestId:$id}){pullRequest{id isDraft}}}',
        variables:{id:pull.node_id}
      })
      if (result.errors || result.data?.markPullRequestReadyForReview?.pullRequest?.isDraft !== false)
        throw Error('Check Ready state on ' + pull.html_url + grantHint('write'))
    }
    const current = await call(path + '/' + ready)
    verify(current)
    if (current.draft) throw Error('PR is still a draft')
    return {url:current.html_url,author:bot,sha,draft:false}
  }

  const qualified = head.includes(':') ? head : repo.split('/')[0] + ':' + head
  const [owner,branch,...extra] = qualified.split(':')
  const origin = source ?? owner + '/' + repo.split('/')[1]
  if (!/^[\w-]+\/[\w.-]+$/.test(origin) || ['.','..'].includes(origin.split('/')[1]) ||
      origin.split('/')[0].toLowerCase() !== owner.toLowerCase() || extra.length || !branch)
    throw Error('Expected --head owner:branch and matching --head-repo owner/project for a renamed fork')
  if (origin.toLowerCase() !== repo.toLowerCase()) {
    const fork = read(origin)
    const targetRepo = read(repo)
    if (fork.full_name.toLowerCase() !== origin.toLowerCase() ||
        (fork.source ?? fork).id !== (targetRepo.source ?? targetRepo).id)
      throw Error('Check the fork network and --head-repo')
  }
  const remote = read(origin + '/git/ref/heads/' + branch.split('/').map(encodeURIComponent).join('/'))
  if (remote.ref !== 'refs/heads/' + branch || remote.object.sha !== sha)
    throw Error('Push the local HEAD to the selected branch before opening the draft')
  const filter = new URLSearchParams({state:'open',head:qualified,base})
  const existing = (await call(path + '?' + filter)).filter(p =>
    p.head.repo?.full_name.toLowerCase() === origin.toLowerCase())
  if (existing.length > 1) throw Error('Multiple matching pull requests')
  const draft = {base,head,title,body,draft:true}
  if (origin.toLowerCase() !== repo.toLowerCase()) draft.head_repo = origin.split('/')[1]
  let pull = existing[0]
  if (!pull) {
    try { pull = await call(path, draft) }
    catch (error) {
      if (/GitHub (403|422) /.test(error.message)) error.message += grantHint('read')
      throw error
    }
  }
  verify(pull)
  if (pull.base.ref !== base || pull.head.ref !== branch || pull.head.repo?.full_name.toLowerCase() !== origin.toLowerCase())
    throw Error('Unexpected PR branches. Inspect ' + pull.html_url)
  return {url:pull.html_url,author:bot,sha,draft:pull.draft,reused:Boolean(existing.length)}
}

if (import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  try {
    const options = Object.fromEntries(['repo','base','head','head-repo','title','file','ready'].map(k=>[k,{type:'string'}]))
    const {values:v} = parseArgs({options})
    validateArgs(v)
    const target = configuredRepository(v.repo)
    const sha = execFileSync('git',['rev-parse','HEAD'],{encoding:'utf8'}).trim()
    const body = v.file && readFileSync(v.file,'utf8').replace(/^\uFEFF/,'')
    console.log(JSON.stringify(await authorPull(target,{...v,sha,body})))
  } catch (error) {
    console.error(error.message)
    process.exitCode = 1
  }
}
