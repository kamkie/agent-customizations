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
    <pre>${escape(lines.join('\n'))}</pre></details>`
})
const template = readFileSync(new URL('../assets/report.html', import.meta.url), 'utf8')
const fields = {
  start, head, note: escape(note), scope: escape(paths.join(', ') || 'All paths'),
  count: files.length === 1 ? '1 file' : files.length + ' files', sections: sections.join('\n')
}
writeFileSync(output, template.replace(/\{\{(\w+)\}\}/g, (_, key) => fields[key]))
