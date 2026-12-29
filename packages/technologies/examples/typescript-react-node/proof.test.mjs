import assert from 'node:assert/strict'
import { test } from 'node:test'
import { assessEvidence, loadCases } from '../../proof.mjs'

const cases = loadCases()

test('a direct bump does not clear a second nested copy', () => {
  const { before, after } = cases.duplicate
  assert.deepEqual(assessEvidence(before), {
    source: 'affected', artifact: 'affected', environments: {}, followUp: 'verify-source',
  })
  assert.deepEqual(assessEvidence(after), {
    source: 'verified', artifact: 'verified', environments: {}, followUp: 'verify-release',
  })

  const omittedNestedPath = structuredClone(before)
  omittedNestedPath.source.inventory.copies.pop()
  omittedNestedPath.source.inventory.complete = false
  assert.equal(assessEvidence(omittedNestedPath).source, 'unverified')
  assert.equal(assessEvidence(omittedNestedPath).artifact, 'affected')

  const ambiguousPath = structuredClone(after)
  ambiguousPath.source.inventory.copies[1].path = ambiguousPath.source.inventory.copies[0].path
  assert.equal(assessEvidence(ambiguousPath).source, 'unverified')
})

test('a breaking parent blocks repair until resolution and affected behavior pass', () => {
  const { before, after } = cases['breaking-parent']
  assert.deepEqual(assessEvidence(before), {
    source: 'blocked', artifact: 'unverified', environments: {}, followUp: 'verify-source',
  })
  assert.deepEqual(assessEvidence(after), {
    source: 'verified', artifact: 'unverified', environments: {}, followUp: 'verify-artifact',
  })
  const installOnly = structuredClone(after)
  delete installOnly.source.behavior
  assert.equal(assessEvidence(installOnly).source, 'unverified')
  installOnly.source.behavior = 'failed'
  assert.equal(assessEvidence(installOnly).source, 'blocked')
})

test('a remaining copy beyond the resolved source still needs a mitigation owner', () => {
  const {before, after} = cases['stale-deployed-artifact']
  const staleArtifact = structuredClone(after)
  staleArtifact.artifact.inventory.copies[0].status = 'affected'
  for (const observed of [staleArtifact, before]) {
    const fix = {status: 'unavailable'}
    const result = assessEvidence({...observed, fix})
    assert.equal(result.source, 'verified')
    assert.equal(result.followUp, 'record-residual-exposure')
    Object.assign(fix, {owner: 'Release team', mitigation: 'Disable import', revisit: 'Vendor release'})
    assert.equal(assessEvidence({...observed, fix}).followUp, 'track-residual-exposure')
  }
})
