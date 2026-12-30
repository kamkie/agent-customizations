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
const htmlTag = /<([a-z][a-z0-9-]*)(?:\s+[a-z_:][a-z0-9_.:-]*(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s"'=<>`]+))?)*\s*\/?>|<\/([a-z][a-z0-9-]*)\s*>/i
const openingTag = new RegExp(htmlTag.source, 'iy')
const codeSpan = /(?<!`)(`+)(?!`)([\s\S]*?)(?<!`)\1(?!`)/
const inline = new RegExp([/\\[\\<`]/, codeSpan, htmlTag, /[*_`#]|\\?\n/].map(re => re.source).join('|'), 'gi')

function headerKind(raw, line, paragraphOpen) {
  if (!line) return 'blank'
  if (leadingColumns(raw) >= 4) return 'body'
  if (paragraphOpen && /^(?:=+|-{2,})$/.test(line)) return 'underline'
  if (/^#{1,6}(?:\s|$)/.test(line)) return 'heading'
  if (/^(?:(?:-\s*){3,}|(?:\*\s*){3,}|(?:_\s*){3,})$/.test(line)) return 'rule'
  if (/^(?:[>|]|`{3,}|~{3,}|(?:[-*+]|\d+[.)])(?:\s|$))/.test(line) ||
      /^\[[^\]]+\]:/.test(line) || /^<(?:!--|\?|!\[CDATA\[|![a-z])/i.test(line)) return 'body'
  return 'prose'
}

// Wait for the end of a paragraph: a Setext underline makes the entire
// paragraph one heading, even when a line inside it looks like a declaration.
function* openingHeader(verdict) {
  let paragraph = []
  let tagEnd = 0
  const source = String(verdict ?? '').replace(/\r\n?/g, '\n') + '\n\n'
  for (const line of source.matchAll(/([^\n]*)\n/g)) {
    const raw = line[1]
    const text = raw.trim()
    // A wrapped tag can include quoted attributes, indentation and a closing
    // angle bracket on its own line. Classify the complete opener once.
    let kind = line.index < tagEnd ? 'prose' : headerKind(raw, text, paragraph.length > 0)
    if (line.index >= tagEnd && kind === 'prose' && text.startsWith('<')) {
      openingTag.lastIndex = line.index + raw.indexOf('<')
      const tag = openingTag.exec(source)
      if (tag) {
        tagEnd = openingTag.lastIndex
        if (blockTag.test(tag[1] || tag[2]) || (!paragraph.length && /^[^\S\n]*\n/.test(source.slice(tagEnd)))) kind = 'body'
      }
    }
    if (kind === 'prose') {
      paragraph.push(text)
      continue
    }
    if (kind === 'underline') {
      yield {kind:'heading', text:paragraph.join('\n'), count:paragraph.length + 1}
    } else {
      if (paragraph.length) yield {kind:'prose', text:paragraph.join('\n'), count:paragraph.length}
      if (kind === 'body') return
      yield {kind, text}
    }
    paragraph = []
  }
}

// Match literal spans before interpreting markup. Map each visible line back
// to its source line: a break adds a visible line, a wrapped tag only a physical one.
function declarations(text, heading) {
  let physical = 1
  const ends = []
  let clean = text.replace(inline, (tag, ticks, literal, open, close) => {
    if (tag.endsWith('\n')) {
      ends.push(physical++)
      return '\n'
    }
    if (tag.startsWith('\\')) return tag
    physical += tag.split('\n').length - 1
    if (ticks) return literal.replace(/\n/g, ' ')
    if (!open && !close) return ''
    const name = (open || close).toLowerCase()
    if (name === 'br') {
      ends.push(physical)
      return '\n'
    }
    return /^(?:a|b|strong|i|em|u|span|code|mark|small|sub|sup|ins)$/.test(name) ? '' : '<' + name + '>'
  })
  ends.push(physical)
  if (heading) clean = clean.replace(/\n/g, ' ')
  const pattern = /^[^\S\n]*REVIEW\s+OUTCOME\s*:\s*(findings|no\s+findings|unable\s+to\s+review)\.?[^\S\n]*$/gim
  const matches = [...clean.matchAll(pattern)]
  const first = matches[0]
  const firstLine = first && ends[clean.slice(0, first.index + first[0].length).split('\n').length - 1]
  return {firstLine, outcomes:matches.map(m => m[1].toLowerCase().replace(/\s+/g, ' '))}
}

// The first declaration must fit in six nonblank lines. Check the rest of the
// opening prose for conflicts, stopping before examples in the body.
function reviewOutcome(verdict) {
  let headerLines = 0
  let declared = null
  let hadProse = false
  for (const {kind, text, count = 1} of openingHeader(verdict)) {
    if (kind === 'blank') {
      if (declared || hadProse) break
      continue
    }
    if (kind === 'rule') {
      if (declared) break
      headerLines += count
      continue
    }
    const {outcomes, firstLine} = declarations(text, kind === 'heading')
    const used = kind === 'heading' ? count : firstLine ?? count
    if (!declared && headerLines + used > 6) return null
    headerLines += count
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
