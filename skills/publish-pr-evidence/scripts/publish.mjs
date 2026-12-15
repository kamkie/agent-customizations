import { spawnSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { pathToFileURL } from 'node:url'

function github(method, path, data) {
  const args = ['api', '--hostname', 'github.com', '--method', method, path]
  if (data) args.push('--input', '-')
  const result = spawnSync('gh', args, {
    input: JSON.stringify(data), encoding: 'utf8', maxBuffer: 64 * 1024 * 1024
  })
  if (result.error) throw result.error
  if (result.status !== 0) {
    const status = Number(result.stderr.match(/\(HTTP (\d+)\)/)?.[1])
    throw Object.assign(new Error(result.stderr.trim() || 'gh api failed'), { status })
  }
  return JSON.parse(result.stdout)
}

export function publish({ url, base, head, name, type, body, fallback }, api = github) {
  const match = /^https:\/\/github\.com\/([\w.-]+\/[\w.-]+)\/pull\/([1-9]\d*)$/.exec(url)
  if (!match || !name?.trim() || /^\d+$/.test(name) || !body.trim() || !fallback.trim())
    throw new Error('Provide the canonical PR URL, descriptive name, report and Markdown fallback')
  const repo = 'repos/' + match[1]
  const pr = repo + '/pulls/' + match[2]
  function checkRange() {
    const live = api('GET', pr)
    if (live.state !== 'open' || live.base.sha !== base || live.head.sha !== head)
      throw new Error('PR closed or range changed. Refresh evidence before publishing.')
  }

  checkRange()
  let saved
  try {
    saved = api('PUT', pr + '/artifacts/' + encodeURIComponent(name), { type, body, commit_oid: head })
  } catch (error) {
    // Surface correctable report errors before using the unavailable-feature fallback.
    if (![403, 404, 405, 501].includes(error.status)) throw error
    checkRange()
    const [summary, detail] = fallback.trim().split(/\r?\n\r?\n(.*)/s)
    const comment = '**' + name + '** · ' + head + '\n\n' + summary +
      (detail ? '\n\n<details><summary>Evidence</summary>\n\n' + detail + '\n\n</details>' : '')
    const posted = api('POST', repo + '/issues/' + match[2] + '/comments', { body: comment })
    try {
      const normalize = text => text.replaceAll('\r\n', '\n')
      if (!posted.html_url || normalize(posted.body) !== normalize(comment))
        throw new Error('Check fallback comment content')
      checkRange()
    } catch (verification) {
      throw new Error('Comment posted at ' + (posted.html_url || url) + '. ' + verification.message)
    }
    return { comment: posted.html_url, head, artifactStatus: error.status }
  }

  const { artifact } = api('GET', pr + '/artifacts/' + saved.number + '?per_page=1')
  if (!Number.isInteger(saved.number) || artifact.number !== saved.number ||
      artifact.commit_oid !== head || artifact.name !== name || artifact.type !== type ||
      artifact.body !== body) throw new Error('Artifact verification failed. Inspect versions on PR.')
  checkRange()
  return { artifact: url + '/artifacts/' + saved.number, head }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [url, base, head, name, report, summary] = process.argv.slice(2)
  const html = /\.html?$/i.test(report)
  if (!report || (!html && !/\.md$/i.test(report)) || (html && !/\.md$/i.test(summary)))
    throw new Error('Expected report.md or report.html with a Markdown fallback file')
  const body = readFileSync(report, 'utf8')
  const fallback = html ? readFileSync(summary, 'utf8') : body
  console.log(publish({ url, base, head, name, body, type: html ? 'embedded_html' : 'generic', fallback }))
}
