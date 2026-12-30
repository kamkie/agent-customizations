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

function columnWidth(prefix) {
  let cols = 0
  for (const ch of prefix) cols += ch === '\t' ? 4 - (cols % 4) : 1
  return cols
}

function reviewOutcome(verdict) {
  const lines = String(verdict ?? '').split(/\r?\n/)
  let candidateCount = 0
  let declared = null
  let i = 0
  // Require the opening declaration on a top-level plain-prose line within 6
  // non-empty lines, before any fence, list, blockquote, or indented code block.
  for (; i < lines.length; i++) {
    const raw = lines[i]
    if (!raw.trim()) continue
    if (leadingColumns(raw) >= 4) return null
    const trimmed = raw.trim()
    if (trimmed.startsWith('>') || /^(?:[-*+]|\d+[.)])\s/.test(trimmed) || /(?:^|\s)(`{3,}|~{3,})/.test(trimmed))
      return null
    const clean = trimmed.replace(/[*_`#]/g, '').trim()
    if (!clean) continue
    candidateCount++
    const match = /^REVIEW OUTCOME\s*:\s*(findings|no findings|unable to review)\.?$/i.exec(clean)
    if (match) {
      declared = match[1].toLowerCase()
      i++
      break
    }
    if (candidateCount >= 6) return null
  }
  if (!declared || declared === 'unable to review') return null
  // Reject if any subsequent top-level unfenced/unquoted line declares a conflicting outcome.
  // Track both top-level fences and list-contained fences (which end on dedent).
  let topFence = null
  let listFence = null
  for (; i < lines.length; i++) {
    const raw = lines[i]
    const trimmed = raw.trim()
    const cols = leadingColumns(raw)
    if (listFence) {
      if (trimmed && cols < listFence.contentCols) {
        listFence = null
      } else {
        const close = /^(`{3,}|~{3,})$/.exec(trimmed)
        if (close && close[1][0] === listFence.char && close[1].length >= listFence.len) listFence = null
        continue
      }
    }
    if (topFence) {
      if (cols <= 3) {
        const close = /^(`{3,}|~{3,})$/.exec(trimmed)
        if (close && close[1][0] === topFence.char && close[1].length >= topFence.len) topFence = null
      }
      continue
    }
    if (!trimmed) continue
    const listOpen = /^( {0,3}(?:[-*+]|\d+[.)])\s+)(`{3,}|~{3,})(.*)$/.exec(raw)
    if (listOpen && !(listOpen[2][0] === '`' && listOpen[3].includes('`'))) {
      listFence = {char: listOpen[2][0], len: listOpen[2].length, contentCols: columnWidth(listOpen[1])}
      continue
    }
    if (cols <= 3) {
      const open = /^ {0,3}(`{3,}|~{3,})(.*)$/.exec(raw)
      if (open && !(open[1][0] === '`' && open[2].includes('`'))) {
        topFence = {char: open[1][0], len: open[1].length}
        continue
      }
    } else {
      const nestedOpen = /^(`{3,}|~{3,})(.*)$/.exec(trimmed)
      if (nestedOpen && !(nestedOpen[1][0] === '`' && nestedOpen[2].includes('`'))) {
        listFence = {char: nestedOpen[1][0], len: nestedOpen[1].length, contentCols: cols}
      }
      continue
    }
    if (trimmed.startsWith('>') || /^(?:[-*+]|\d+[.)])\s/.test(trimmed)) continue
    const clean = trimmed.replace(/[*_`#]/g, '').trim()
    const match = /^REVIEW OUTCOME\s*:\s*(findings|no findings|unable to review)\.?$/i.exec(clean)
    if (match && match[1].toLowerCase() !== declared) return null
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
