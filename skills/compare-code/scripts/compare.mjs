import { execFileSync } from 'node:child_process'
import { readFileSync, writeFileSync } from 'node:fs'

const [start, head, output, note, ...paths] = process.argv.slice(2)
if (!note || ![start, head].every(id => /^(?:[a-f0-9]{40}|[a-f0-9]{64})$/.test(id)))
  throw new Error('Expected two full commit IDs, report path, tour note and optional paths')

function git(...args) {
  return execFileSync('git', args, { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 })
}
for (const id of [start, head]) {
  if (git('cat-file', '-t', id).trim() !== 'commit') throw new Error('Expected commit ' + id)
}
const patch = git('--literal-pathspecs', '-c', 'core.quotePath=false', 'diff',
  '--no-color', '--no-ext-diff', '--no-textconv', '--src-prefix=a/', '--dst-prefix=b/',
  '--find-renames', '--unified=3', start, head, '--', ...paths)
if (!patch) throw new Error('No changes in selected range and paths')

function escape(text) {
  return text.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;')
}

// GitHub's embedded preview can display HTML without running a startup script.
// Build both layouts once so the native radio controls can switch them with CSS.
function layouts(lines) {
  const split = [], unified = []
  let old, next, removed = [], paired = 0
  const cell = (number, text, style = '') =>
    `<div class="cell${style}"><span class="num">${number}</span><span>${text}</span></div>`
  for (const line of lines) {
    const hunk = /^@@ -(\d+)(?:,\d+)? \+(\d+)/.exec(line)
    if (hunk) { old = Number(hunk[1]); next = Number(hunk[2]) }
    const text = escape(line)
    if (old === undefined || !['+', '-', ' '].includes(line[0])) {
      if (!line.startsWith('\\')) { removed = []; paired = 0 }
      const meta = `<div class="meta">${text}</div>`
      split.push(meta)
      unified.push(meta)
      continue
    }
    const add = line[0] === '+', del = line[0] === '-'
    const left = add ? '' : old++, right = del ? '' : next++
    unified.push(cell(String(left).padEnd(6) + right, text, add ? ' plus' : del ? ' minus' : ''))
    if (add) {
      const addition = cell(right, text, ' plus')
      if (paired < removed.length) split[removed[paired++]] += addition
      else split.push('<div></div>' + addition)
    } else if (del) {
      removed.push(split.length)
      split.push(cell(left, text, ' minus'))
    } else {
      removed = []
      paired = 0
      split.push(cell(left, text) + cell(right, text))
    }
  }
  const rows = entries => entries.map(row => `<div class="row">${row}</div>`).join('\n')
  return `<div class="split">${rows(split)}</div><div class="unified">${rows(unified)}</div>`
}

const files = patch.replace(/\n$/, '').split(/^diff --git /m).slice(1)
const sections = files.map((file, i) => {
  const [title, ...lines] = file.split('\n')
  const hunk = lines.findIndex(line => line.startsWith('@@ '))
  const body = hunk === -1 ? [] : lines.slice(hunk)
  const count = prefix => body.filter(line => line.startsWith(prefix)).length
  const metadata = lines.slice(0, hunk === -1 ? lines.length : hunk)
  const from = metadata.find(line => line.startsWith('rename from '))
  const to = metadata.find(line => line.startsWith('rename to '))
  const label = from && to ? from.slice(12) + ' → ' + to.slice(10) : title.replace(/^a\/(.+) b\/\1$/, '$1')
  return `<details open id="file-${i+1}"><summary>${escape(label)}
    <span class="stats"><b>+${count('+')}</b> −${count('-')}</span></summary>
    ${layouts(lines)}</details>`
})
const template = readFileSync(new URL('../assets/report.html', import.meta.url), 'utf8')
const fields = {
  start, head, note: escape(note), scope: escape(paths.join(', ') || 'All paths'),
  count: files.length === 1 ? '1 file' : files.length + ' files', sections: sections.join('\n')
}
writeFileSync(output, template.replace(/\{\{(\w+)\}\}/g, (_, key) => fields[key]))
