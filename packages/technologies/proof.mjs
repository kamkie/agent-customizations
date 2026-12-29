import { readFileSync } from 'node:fs'

export function loadCases() {
  return JSON.parse(readFileSync(new URL('./fixtures/dependency-cases.json', import.meta.url), 'utf8'))
}

function exactIdentity(value) {
  return typeof value === 'string' && value === value.trim() ? value : ''
}

function copiesStatus(inventory) {
  if (!Array.isArray(inventory?.copies)) return 'unverified'
  if (inventory.copies.some(copy => copy?.status === 'affected')) return 'affected'
  if (inventory.complete !== true) return 'unverified'

  const identities = new Set()
  for (const copy of inventory.copies) {
    if (!copy?.path || !copy.version || !exactIdentity(copy.identity) || identities.has(copy.path)) return 'unverified'
    identities.add(copy.path)
    if (copy.status === 'backport') {
      if (!copy.vendorReference || copy.confirmedIdentity !== copy.identity) return 'unverified'
    } else if (copy.status !== 'unaffected' || !copy.reference) {
      return 'unverified'
    }
  }

  return 'clear'
}

function sourceStatus(source) {
  if (source?.resolution === 'failed' || source?.behavior === 'failed') return 'blocked'
  const copies = copiesStatus(source?.inventory)
  if (copies === 'affected') return 'affected'
  if (copies === 'clear' && source?.revision && source.resolution === 'passed' && source.behavior === 'passed') {
    return 'verified'
  }
  return 'unverified'
}

function artifactStatus(artifact, source) {
  const copies = copiesStatus(artifact?.inventory)
  if (copies === 'affected') return 'affected'
  if (copies === 'clear' && exactIdentity(artifact?.identity) && source?.revision &&
      artifact.sourceRevision === source.revision && artifact.behavior === 'passed') {
    return 'verified'
  }
  return 'unverified'
}

function environmentStatus(environment, artifact, artifactResult) {
  const deployed = environment?.deployment
  const report = environment?.inventory
  const identity = exactIdentity(deployed?.identity)
  const scanned = exactIdentity(report?.artifactIdentity)
  const candidate = exactIdentity(artifact?.identity)
  const copies = copiesStatus(report)
  if (copies === 'affected' && (!identity || !scanned)) return 'affected-inventory-unmatched'
  if (!identity) return 'unverified'
  const matchingReport = scanned === identity
  if (matchingReport && copies === 'affected') return 'affected'
  if (candidate && identity !== candidate) return 'different-artifact'

  if (artifactResult === 'verified' && matchingReport && copies === 'clear' &&
      report.comparable === true && Number.isFinite(Date.parse(deployed.observedAt)) &&
      Date.parse(report.observedAt) > Date.parse(deployed.observedAt)) {
    return 'verified'
  }

  return 'awaiting-inventory'
}

// Evaluate the supplied observations only. An inventory's completeness, copy
// verdicts, reference and comparable data are assertions supplied by its reviewer.
export function assessEvidence({ source, artifact, environments = {}, fix, release }) {
  const sourceResult = sourceStatus(source)
  const artifactResult = artifactStatus(artifact, source)
  const environmentResults = Object.fromEntries(
    Object.entries(environments).map(([name, observation]) =>
      [name, environmentStatus(observation, artifact, artifactResult)]),
  )

  let followUp = 'verify-source'
  const exposureOpen = [sourceResult, artifactResult, ...Object.values(environmentResults)]
    .some(state => state === 'affected' || state === 'affected-inventory-unmatched')
  if (fix?.status === 'unavailable' && (sourceResult !== 'verified' || exposureOpen)) {
    followUp = fix.owner && fix.mitigation && fix.revisit ? 'track-residual-exposure' : 'record-residual-exposure'
  } else if (sourceResult === 'verified') {
    followUp = 'verify-artifact'
    if (artifactResult === 'verified') {
      followUp = 'verify-release'
      if (!exposureOpen && Array.isArray(release?.requiredEnvironments) && release.requiredEnvironments.length > 0 &&
          release.requiredEnvironments.every(name => environmentResults[name] === 'verified')) {
        followUp = 'record-owner-disposition'
      }
    }
  }

  return { source: sourceResult, artifact: artifactResult, environments: environmentResults, followUp }
}
