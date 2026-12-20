import {execFileSync} from 'node:child_process'
import {readFileSync} from 'node:fs'
import {resolve} from 'node:path'
import {parseArgs} from 'node:util'
import {pathToFileURL} from 'node:url'
import {appClient,configuredRepository} from './github-review.mjs'

export async function authorPull(target, {base,head,title,body,sha,ready}, client = appClient) {
  const {repo} = target
  if (ready !== undefined ? !/^[1-9]\d*$/.test(ready) || base || head || title || body
    : !base || !head || !title?.trim() || !body?.trim())
    throw Error('Supply --ready NUMBER or --base BRANCH --head BRANCH --title TITLE --file BODY')
  const {bot,call} = await client(target)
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
        throw Error('Check Ready state on ' + pull.html_url)
    }
    const current = await call(path + '/' + ready)
    verify(current)
    if (current.draft) throw Error('PR is still a draft')
    return {url:current.html_url,author:bot,sha,draft:false}
  }

  const qualified = head.includes(':') ? head : repo.split('/')[0] + ':' + head
  const filter = new URLSearchParams({state:'open',head:qualified,base})
  const existing = await call(path + '?' + filter)
  if (existing.length > 1) throw Error('Multiple matching pull requests')
  const pull = existing[0] ?? await call(path, {base,head,title,body,draft:true})
  verify(pull)
  if (pull.base.ref !== base || pull.head.ref !== qualified.split(':')[1] ||
      pull.head.repo?.owner.login.toLowerCase() !== qualified.split(':')[0].toLowerCase())
    throw Error('Unexpected PR branches. Inspect ' + pull.html_url)
  return {url:pull.html_url,author:bot,sha,draft:pull.draft,reused:Boolean(existing.length)}
}

if (import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  try {
    const options = Object.fromEntries(['repo','base','head','title','file','ready'].map(k=>[k,{type:'string'}]))
    const {values:v} = parseArgs({options})
    const target = configuredRepository(v.repo)
    const sha = execFileSync('git',['rev-parse','HEAD'],{encoding:'utf8'}).trim()
    if (v.head && !v.head.includes(':')) {
      const branch = encodeURIComponent(v.head)
      const remote = execFileSync('gh',['api','--hostname','github.com','repos/' + target.repo +
        '/branches/' + branch,'--jq','.commit.sha'],{encoding:'utf8'}).trim()
      if (remote !== sha) throw Error('Push the local HEAD to the selected branch before opening the draft')
    }
    const body = v.file && readFileSync(v.file,'utf8').replace(/^\uFEFF/,'')
    console.log(JSON.stringify(await authorPull(target,{...v,sha,body})))
  } catch (error) {
    console.error(error.message)
    process.exitCode = 1
  }
}
