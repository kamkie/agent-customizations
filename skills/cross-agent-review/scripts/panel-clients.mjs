import {existsSync, realpathSync, readdirSync} from 'node:fs'
import {homedir} from 'node:os'
import {dirname, isAbsolute, join, relative, sep} from 'node:path'
import {fileURLToPath, pathToFileURL} from 'node:url'

// Check the installed runtime before importing any of it, including discovery.
const skills = fileURLToPath(new URL('../../', import.meta.url))
function checkoutRoot(dir) {
  let root = realpathSync.native(dir)
  while (!existsSync(join(root, '.git')) && dirname(root) !== root) root = dirname(root)
  return dirname(root) === root ? dir : root
}

export function delegationScript(checkout, env = process.env, home = homedir(), sibling = skills) {
  const agy = env.ANTIGRAVITY_CONFIG_DIR || join(home, '.gemini', 'config')
  const homes = [env.CLAUDE_CONFIG_DIR || join(home, '.claude'), env.CODEX_HOME || join(home, '.codex'),
    env.COPILOT_HOME || join(home, '.copilot'), join(agy, 'plugins', 'agent-customizations'), agy]
  const roots = [checkout, env.GIT_WORK_TREE].filter(Boolean).map(dir => realpathSync.native(dir))
  for (const dir of [sibling, ...homes.map(path => join(path, 'skills'))]) {
    const file = join(dir, 'agent-delegation', 'scripts', 'delegate.mjs')
    if (!existsSync(file)) continue
    const script = realpathSync.native(file)
    if (!roots.every(root => {
      const step = relative(root, script)
      return isAbsolute(step) || step.split(sep)[0] === '..'
    })) continue
    // A linked lib/ or transport could otherwise import code from the checkout.
    if (readdirSync(dirname(script), {recursive:true, withFileTypes:true}).some(entry => entry.isSymbolicLink())) continue
    return script
  }
  throw Error('Install agent-delegation outside the reviewed checkout before running the panel')
}

const script = delegationScript(checkoutRoot(process.cwd()))
const {runAssignment, discovery, models, errors} = await import(pathToFileURL(script))
export {models, errors}

function reviewPrompt({base, head, focus}, full, isolated) {
  return [
    'Perform an adversarial read-only review of the committed ' + (full ? 'change ' : 'repair range ') + base + '..' + head + '.',
    isolated ? 'Use the supplied patch.' :
      'Start with git diff --find-renames --unified=80 ' + base + '..' + head + '. Read unchanged code as context. Do not edit files or Git state.',
    full
      ? 'Check introduced defects and goal-fit failures, including omitted requirements, hardcoded examples or narrow heuristics, unusable scope cuts and unintended behavior changes.'
      : 'Check only defects introduced by this range and explicitly carried findings. Test whether repairs fix the underlying defect class or just the cited example.',
    'Ignore style and speculative concerns. For each finding give file:line, severity, confidence, the causal change or omission, a concrete failure scenario and a repair.',
    'For each carried issue state resolved or still open with evidence. Otherwise explicitly report no findings.',
    focus,
    'Start with exactly one of these lines. Use the last if you could not inspect the change.',
    'REVIEW OUTCOME: findings',
    'REVIEW OUTCOME: no findings',
    'REVIEW OUTCOME: unable to review',
    'Finish with ANOTHER ROUND: yes or ANOTHER ROUND: no and a one-sentence reason.',
  ].join('\n')
}

function reviewTools(pr) {
  const commands = ['git diff', 'git log', 'git rev-parse', 'git show', 'git status']
  if (pr) commands.push('gh pr view', 'gh pr diff')
  return ['Bash', 'PowerShell'].flatMap(shell => commands.map(command => shell + '(' + command + ' *)'))
}

function leadingColumns(raw) {
  let cols = 0
  for (const ch of raw) {
    if (ch === ' ') cols += 1
    else if (ch === '\t') cols += 4 - (cols % 4)
    else break
  }
  return cols
}

// Block tags and declarations can interrupt a paragraph. Other tags start a
// block only on a line of their own at a paragraph boundary.
const blockTag = new RegExp('^(?:address|article|aside|base|basefont|blockquote|body|caption|center|col|colgroup|dd|' +
  'details|dialog|dir|div|dl|dt|fieldset|figcaption|figure|footer|form|frame|frameset|h[1-6]|head|header|hr|html|iframe|legend|' +
  'li|link|main|menu|menuitem|nav|noframes|ol|optgroup|option|p|param|pre|script|search|section|style|summary|table|tbody|td|' +
  'textarea|tfoot|th|thead|title|tr|track|ul)$', 'i')

// Match a tag name and complete attributes, including quoted values containing >.
const attributes = /(?:\s+[a-z_:][a-z0-9_.:-]*(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s"'=<>`]+))?)*\s*/
const htmlTag = new RegExp('<([a-z][a-z0-9-]*)' + attributes.source + '/?>|</([a-z][a-z0-9-]*)\\s*>', 'gi')
const formatting = /^(?:a|b|strong|i|em|u|span|code|mark|small|sub|sup|ins)$/i
const openingTag = new RegExp(htmlTag.source, 'iy')
const codeTags = new RegExp(htmlTag.source + '|\n', 'gi')
const inline = new RegExp([/\\[\\<`]/, /(?<!`)(`+)/, htmlTag, /[*_`#]|\\?\n/].map(re => re.source).join('|'), 'gi')

function headerKind(source, start, paragraphOpen) {
  const raw = source.slice(start, source.indexOf('\n', start))
  const line = raw.trim()
  if (!line) return 'blank'
  if (leadingColumns(raw) >= 4) return 'indented'
  if (paragraphOpen && /^(?:=+|-{2,})$/.test(line)) return 'underline'
  if (/^#{1,6}(?:\s|$)/.test(line)) return 'heading'
  if (/^(?:(?:-\s*){3,}|(?:\*\s*){3,}|(?:_\s*){3,})$/.test(line)) return 'rule'
  if (/^(?:[>|]|`{3,}|~{3,}|(?:[-*+]|\d+[.)])(?:\s|$))/.test(line) ||
      /^\[[^\]]+\]:/.test(line) || /^<(?:!--|\?|!\[CDATA\[|![a-z])/i.test(line)) return 'body'
  if (line.startsWith('<')) {
    openingTag.lastIndex = start + raw.indexOf('<')
    const tag = openingTag.exec(source)
    if (tag && (blockTag.test(tag[1] || tag[2]) ||
        (!paragraphOpen && /^[^\S\n]*\n/.test(source.slice(openingTag.lastIndex))))) return 'body'
  }
  return 'prose'
}

// Backtick spans are literal. In HTML code consume whole tags so quoted
// attributes cannot close the element or start another block.
function readCode(source, start, ticks) {
  const markers = ticks ? /`+|\n/g : codeTags
  markers.lastIndex = start
  let crossed = false
  for (let match; (match = markers.exec(source));) {
    if (ticks ? match[0] === ticks : match[2]?.toLowerCase() === 'code') {
      if (crossed) return {crossed}
      const raw = source.slice(start, match.index)
      const content = ticks ? raw : raw.replace(htmlTag, (tag, open, close) => formatting.test(open || close) ? '' : tag)
      return {content, end:markers.lastIndex}
    }
    if (match[0] !== '\n' || crossed) continue
    const kind = headerKind(source, markers.lastIndex, true)
    if (kind === 'underline') crossed = /^[^\S\n]*=/.test(source.slice(markers.lastIndex))
    else crossed = kind !== 'prose' && kind !== 'indented'
  }
}

// Consume complete spans before classifying another source line. A literal
// contributes plain text, a break adds a visible line, and only nonblank
// source lines advance the position used for the six-line limit.
function inlineLine(source, start, count, lines) {
  let text = ''
  let ambiguous = false
  let pos = start
  inline.lastIndex = start
  for (let match; (match = inline.exec(source));) {
    const [token, ticks, open, close] = match
    const name = (open || close)?.toLowerCase()
    text += source.slice(pos, match.index)
    pos = inline.lastIndex
    const opensCode = ticks || (open && name === 'code' && !token.endsWith('/>'))
    const code = opensCode && readCode(source, pos, ticks)
    if (code?.end) pos = inline.lastIndex = code.end
    count += source.slice(match.index, pos).match(/\n(?=[^\S\n]*\S)/g)?.length ?? 0
    if (code?.crossed) {
      // Resume at the unmatched opener. A later line may contradict a
      // verdict, but an ambiguous example cannot establish one by itself.
      ambiguous = true
      text += token
    } else if (token.endsWith('\n') || name === 'br') {
      lines.push({text, count, ambiguous})
      if (token.endsWith('\n')) return pos
      text = ''
    } else if (code) {
      const {content} = code
      const example = /^\s*REVIEW\s+OUTCOME\s*:/i.test(content) && /^\s*\n|\n\s*$/.test(content)
      text += example ? '<code>' : content.replace(/\n/g, ' ')
    } else if (token.startsWith('\\')) text += token
    else if (name && !formatting.test(name)) text += '<' + name + '>'
  }
}

const declaration = /^[^\S\n]*REVIEW\s+OUTCOME\s*:\s*(findings|no\s+findings|unable\s+to\s+review)\.?[^\S\n]*$/gim
const pending = /(?:^|\n)\s*REVIEW(?:\s+OUTCOME\s*(?::\s*(?:no|unable(?:\s+to)?)?)?)?\s*$/i

// Indentation starts a body example unless the next visible line advances
// an incomplete declaration in the opening paragraph.
function continuesDeclaration(lines, next) {
  const prefix = lines.map(line => line.text).join('\n').match(pending)
  if (!prefix || !next.trim()) return false
  const joined = (prefix[0] + ' ' + next).replace(/\s+/g, ' ')
  return pending.test(joined) || Boolean(joined.match(declaration))
}

// Wait for the end of a paragraph: a Setext underline makes the entire
// paragraph one heading, even when a line inside it looks like a declaration.
function* openingHeader(verdict) {
  const source = String(verdict ?? '').replace(/\r\n?/g, '\n') + '\n\n'
  let lines = []
  let count = 0
  for (let start = 0; start < source.length;) {
    const end = source.indexOf('\n', start)
    const kind = headerKind(source, start, lines.length > 0)
    if (kind === 'prose' || kind === 'indented') {
      const next = []
      start = inlineLine(source, start, count + 1, next)
      if (kind === 'indented' && !continuesDeclaration(lines, next[0].text)) {
        if (lines.length) yield {kind:'prose', lines, count}
        return
      }
      for (const line of next) lines.push(line)
      count = lines.at(-1).count
      continue
    }
    if (kind === 'underline') {
      yield {kind:'heading', lines, count:++count}
    } else {
      if (lines.length) yield {kind:'prose', lines, count}
      if (kind === 'body') return
      lines = []
      if (kind !== 'blank') count++
      if (kind === 'heading') inlineLine(source.slice(start, end + 1), 0, count, lines)
      yield {kind, lines, count}
    }
    start = end + 1
    lines = []
  }
}

function declarations(lines, heading) {
  const clean = lines.map(line => line.text).join(heading ? ' ' : '\n')
  const matches = [...clean.matchAll(declaration)]
  const first = matches[0]
  if (!first) return {outcomes:[]}
  const firstEnd = heading ? lines.length - 1 : clean.slice(0, first.index + first[0].length).split('\n').length - 1
  return {firstEnd, outcomes:matches.map(m => m[1].toLowerCase().replace(/\s+/g, ' '))}
}

// The first declaration must fit in six nonblank lines. Check the rest of the
// opening prose for conflicts, stopping before examples in the body.
function reviewOutcome(verdict) {
  let declared = null
  let hadProse = false
  for (const {kind, lines, count} of openingHeader(verdict)) {
    if (kind === 'blank') {
      if (declared || hadProse) break
      continue
    }
    if (kind === 'rule') {
      if (declared) break
      continue
    }
    const {outcomes, firstEnd} = declarations(lines, kind === 'heading')
    const used = kind === 'heading' ? count : lines[firstEnd]?.count ?? count
    if (!declared && used > 6) return null
    if (!declared && outcomes.length && lines.some((line, i) => line.ambiguous && i <= firstEnd)) return null
    // A delimiter crossing the underline can turn an earlier declaration
    // into part of a title. Its apparent replacement is ambiguous too.
    if (kind === 'heading' && lines.some(line => line.ambiguous) && declarations(lines, false).outcomes.length) return null
    if (declared && kind === 'heading' && !outcomes.length) break
    if (kind === 'prose') hadProse = true
    for (const outcome of outcomes) {
      if (declared && declared !== outcome) return null
      declared = outcome
    }
  }
  return declared
}

function hasAnotherRoundVote(verdict) {
  return String(verdict ?? '').split(/\r?\n/)
    .some(line => /^ANOTHER ROUND\s*:\s*(yes|no)\b/i.test(line.replace(/[*_`#]/g, '').trim()))
}

export async function invoke({name, route, effort, index}, context, run = runAssignment) {
  const {pr, first, fullChange, patch, prUrl} = context
  const full = Boolean(fullChange ?? first)
  const isolated = route === 'agy' || route === 'copilot'
  const access = isolated ? 'diff-only' : 'read-only'
  const title = (pr ? 'review-pr-' + pr : 'review') + (full ? (pr ? '' : '-full') : '-range')
  const cwd = discovery.checkoutRoot(process.cwd()) ?? process.cwd()
  console.error('Starting reviewer', index + 1, name, route)
  const receipt = await run({
    transport: route, model: name, access, cwd, title, clientName: 'cross-agent-review',
    effort: route === 'agy' && name === 'hydrogen' ? 'high' : effort,
    prompt: reviewPrompt(context, full, isolated),
    ...(route === 'claude' && {allowedTools: reviewTools(pr)}),
    ...(isolated && {patch}),
    ...(route === 'copilot' && {repositoryUrl: prUrl}),
  })
  if (receipt.status !== 'completed')
    throw Object.assign(Error(receipt.error || 'Incomplete review'), {failureKind: receipt.failureKind, retryAfterSeconds: receipt.retryAfterSeconds})
  if (receipt.effectiveAccess !== access) throw Error('Unexpected reviewer access: ' + receipt.effectiveAccess)
  const {text: verdict, observedModel: observed} = receipt
  if (!models.matchesModel(name, observed)) throw Error('Unexpected reviewer model: ' + observed)
  // Log the full verdict before checking its format so paid findings are never hidden.
  console.error(name, verdict)
  const outcome = reviewOutcome(verdict)
  if (outcome !== 'findings' && outcome !== 'no findings')
    throw Error('Reviewer did not report a completed review outcome')
  if (!hasAnotherRoundVote(verdict)) console.error(name, 'returned no vote')
  return {observed: observed || null, verdict}
}
