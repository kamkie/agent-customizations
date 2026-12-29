import {readFileSync, realpathSync} from 'node:fs'

const template = JSON.parse(readFileSync(new URL('./template.json', import.meta.url)))
const stages = ['design', 'delivery', 'outcome']

// The blank record doubles as the list of required fields. Empty arrays
// describe lists of zero or more IDs, one sample row means one or more rows.
function fields(value, sample, path, errors) {
  if (typeof sample === 'string') {
    if (typeof value !== 'string' || !value.trim()) errors.push(path + ' needs text')
  } else if (Array.isArray(sample)) {
    if (!Array.isArray(value) || (sample.length && !value.length)) {
      errors.push(path + (sample.length ? ' needs entries' : ' needs a list'))
    } else {
      value.forEach((row, i) => fields(row, sample[0] ?? '', path + '[' + i + ']', errors))
    }
  } else if (!value || typeof value !== 'object' || Array.isArray(value)) {
    errors.push(path + ' needs an object')
  } else {
    for (const [key, child] of Object.entries(sample)) {
      fields(value[key], child, path + '.' + key, errors)
    }
  }
}

export function check(record, stage = 'outcome') {
  if (!stages.includes(stage)) return ['Choose design, delivery or outcome']
  const errors = []
  const {delivery, evidence, outcome, ...design} = template
  const required = stage === 'design' ? design :
    stage === 'delivery' ? {...design, delivery, evidence} : template
  fields(record, required, 'record', errors)
  if (errors.length) return errors

  function index(rows, name, key = 'id') {
    const byId = new Map()
    for (const row of rows) {
      const id = row[key]
      if (id.trim() !== id || byId.has(id)) errors.push(name + ' invalid or duplicate ID ' + id)
      byId.set(id, row)
    }
    return byId
  }

  const {requirements, plan, cases, challenge} = record
  index(record.glossary, 'glossary', 'term')
  const rules = index(requirements, 'requirements')
  const steps = index(plan, 'plan')
  const tests = index(cases, 'cases')
  const done = new Set()
  for (const step of plan) {
    for (const dep of step.dependsOn) {
      if (!done.has(dep)) errors.push(step.id + ' needs an earlier step ' + dep)
    }
    done.add(step.id)
    if (!cases.some(c => c.step === step.id)) errors.push(step.id + ' lacks a case')
  }
  for (const rule of requirements) {
    if (rule.goal !== record.intent.id) errors.push(rule.id + ' unknown goal ' + rule.goal)
    if (!cases.some(c => c.requirement === rule.id)) errors.push(rule.id + ' lacks a case')
  }
  for (const c of cases) {
    if (!rules.has(c.requirement)) errors.push(c.id + ' unknown requirement ' + c.requirement)
    if (!steps.has(c.step)) errors.push(c.id + ' unknown step ' + c.step)
  }
  if (challenge.reader.trim().toLowerCase() === record.intake.author.trim().toLowerCase()) {
    errors.push('challenge names the author as reader')
  }
  if (tests.get(challenge.case)?.requirement !== challenge.requirement) {
    errors.push('challenge needs a case for ' + challenge.requirement)
  }
  if (stage === 'design') return errors

  const runs = index(record.evidence, 'evidence', 'case')
  for (const c of cases) {
    if (!runs.has(c.id)) errors.push(c.id + ' missing evidence')
  }
  for (const run of record.evidence) {
    const c = tests.get(run.case)
    if (!c) errors.push('unknown evidence case ' + run.case)
    else if (run.actual !== c.expected) errors.push(run.case + ' expected ' + c.expected + ', saw ' + run.actual)
    if (run.revision !== record.delivery.revision) errors.push(run.case + ' stale revision')
  }
  if (stage === 'outcome') {
    for (const key of ['revision', 'artifact']) {
      if (record.outcome[key] !== record.delivery[key]) errors.push('outcome mismatched ' + key)
    }
    if (record.outcome.target !== record.release.target) errors.push('outcome mismatched target')
    if (record.outcome.actual !== record.release.expected) errors.push('outcome differs from release expectation')
  }
  return errors
}

if (process.argv[1] && realpathSync(process.argv[1]) === realpathSync(new URL(import.meta.url))) {
  const [, , path, stage = 'outcome', ...extra] = process.argv
  try {
    if (!path || extra.length) throw Error('Usage: node check.mjs FILE [design|delivery|outcome]')
    const errors = check(JSON.parse(readFileSync(path, 'utf8').replace(/^\uFEFF/, '')), stage)
    if (errors.length) throw Error(errors.join('\n'))
    console.log(stage + ' record consistent')
  } catch (error) {
    console.error(error.message)
    process.exitCode = 1
  }
}
