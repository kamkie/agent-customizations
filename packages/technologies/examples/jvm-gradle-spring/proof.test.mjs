import assert from 'node:assert/strict'
import { test } from 'node:test'
import { assessEvidence, loadCases } from '../../proof.mjs'

const cases = loadCases()
const assess = assessEvidence

test('backport requires vendor confirmation for the exact shipped build', () => {
  const { before, after } = cases.backport
  assert.deepEqual(assess(before), {
    source: 'unverified', artifact: 'unverified', environments: {}, followUp: 'verify-source',
  })
  assert.deepEqual(assess(after), {
    source: 'verified', artifact: 'verified', environments: {}, followUp: 'verify-release',
  })
  const repackaged = structuredClone(after)
  repackaged.artifact.inventory.copies[0].identity = 'vendor-build-8'
  assert.equal(assess(repackaged).artifact, 'unverified')
})

test('an unavailable fix leaves exposure open even after assigning responsibility', () => {
  const { before, after } = cases['no-fix']
  assert.deepEqual(assess(before), {
    source: 'affected', artifact: 'unverified', environments: {}, followUp: 'record-residual-exposure',
  })
  assert.deepEqual(assess(after), {
    source: 'affected', artifact: 'unverified', environments: {}, followUp: 'track-residual-exposure',
  })
})

test('upgrading a build dependency leaves a separately packaged runtime copy affected', () => {
  const { before, after } = cases['runtime-vs-build']
  assert.deepEqual(assess(before), {
    source: 'affected', artifact: 'affected', environments: {}, followUp: 'verify-source',
  })
  assert.deepEqual(assess(after), {
    source: 'verified', artifact: 'verified', environments: {}, followUp: 'verify-release',
  })
  const onlyBuildInspected = structuredClone(after)
  onlyBuildInspected.source.inventory.copies.pop()
  onlyBuildInspected.source.inventory.complete = false
  assert.equal(assess(onlyBuildInspected).source, 'unverified')
  const oldArtifact = { ...after, artifact: { ...after.artifact, sourceRevision: 'old' } }
  assert.equal(assess(oldArtifact).artifact, 'unverified')
})

test('a report with unresolved identity stays open outside the release subset', () => {
  const {before, after} = cases['stale-deployed-artifact']
  const release = {requiredEnvironments: ['uat']}
  for (const change of [
    row => { delete row.deployment },
    row => { row.deployment.identity = ' ' },
    row => { row.deployment.identity += '\n' },
    row => { row.inventory.artifactIdentity = ' ' + row.inventory.artifactIdentity },
    row => { row.inventory.artifactIdentity += '\t'; row.deployment.identity += '\t' },
    row => { delete row.inventory.artifactIdentity },
    row => { delete row.deployment; delete row.inventory.artifactIdentity },
  ]) {
    const observation = structuredClone(before)
    change(observation.environments.production)
    const result = assess({...observation, release})
    assert.equal(result.environments.production, 'affected-inventory-unmatched')
    assert.equal(result.followUp, 'verify-release')
    const noFix = assess({...observation, release, fix: {status: 'unavailable'}})
    assert.equal(noFix.followUp, 'record-residual-exposure')
  }
  const different = structuredClone(after)
  different.environments.production.inventory = before.environments.production.inventory
  assert.equal(assess(different).environments.production, 'awaiting-inventory')
  assert.equal(assess(different).followUp, 'verify-release')
  assert.equal(assess({...different, release}).followUp, 'record-owner-disposition')
  const padded = structuredClone(after)
  padded.artifact.identity += ' '
  padded.environments.production.deployment.identity = padded.artifact.identity
  padded.environments.production.inventory.artifactIdentity = padded.artifact.identity
  assert.equal(assess(padded).artifact, 'unverified')
  assert.equal(assess(padded).environments.production, 'unverified')
  const paddedCopy = structuredClone(after)
  paddedCopy.artifact.inventory.copies[0].identity += '\n'
  assert.equal(assess(paddedCopy).artifact, 'unverified')
  for (const copies of [{}, [null]]) {
    const incomplete = structuredClone(after)
    incomplete.environments.production.inventory.copies = copies
    assert.equal(assess(incomplete).followUp, 'verify-release')
  }
})

test('candidate and UAT evidence cannot close production on an old digest', () => {
  const { before, after } = cases['stale-deployed-artifact']
  assert.deepEqual(assess(before), {
    source: 'verified', artifact: 'verified',
    environments: { uat: 'verified', production: 'affected' },
    followUp: 'verify-release',
  })
  const missingOldInventory = structuredClone(before)
  const subset = {requiredEnvironments: ['uat']}
  assert.equal(assess({...before, release: subset}).followUp, 'verify-release')
  assert.equal(assess({...after, release: subset}).followUp, 'record-owner-disposition')
  const remaining = assess({...before, release: subset, fix: {status: 'unavailable'}})
  assert.equal(remaining.followUp, 'record-residual-exposure')
  delete missingOldInventory.environments.production.inventory
  assert.equal(assess(missingOldInventory).environments.production, 'different-artifact')

  for (const patch of [
    { observedAt: after.environments.production.deployment.observedAt },
    { artifactIdentity: 'example:old' },
    { comparable: false },
    { complete: false },
  ]) {
    const candidate = structuredClone(after)
    Object.assign(candidate.environments.production.inventory, patch)
    const result = assess(candidate)
    assert.equal(result.environments.production, 'awaiting-inventory')
    assert.equal(result.followUp, 'verify-release')
  }

  assert.deepEqual(assess(after), {
    source: 'verified', artifact: 'verified',
    environments: { uat: 'verified', production: 'verified' },
    followUp: 'record-owner-disposition',
  })
})
