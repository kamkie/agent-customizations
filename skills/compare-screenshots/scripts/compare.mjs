import { readFileSync, writeFileSync } from 'node:fs'

const [before, after, output, base, head, note] = process.argv.slice(2)
if (!note) throw new Error('Expected two PNGs, output path, two labels and an observation')

function png(path) {
  const data = readFileSync(path)
  if (data.length < 33 || data.subarray(0, 16).toString('hex') !== '89504e470d0a1a0a0000000d49484452')
    throw new Error('Expected a PNG screenshot')
  return {
    size: data.readUInt32BE(16) + ' × ' + data.readUInt32BE(20),
    src: 'data:image/png;base64,' + data.toString('base64')
  }
}
const left = png(before), right = png(after)
if (left.size !== right.size) throw new Error('Recapture at the same dimensions and pixel ratio')
const fields = { before: left.src, after: right.src, size: left.size, base, head, note }
const template = readFileSync(new URL('../assets/report.html', import.meta.url), 'utf8')
writeFileSync(output, template.replace(/\{\{(\w+)\}\}/g, (_, key) =>
  fields[key].replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;')))
