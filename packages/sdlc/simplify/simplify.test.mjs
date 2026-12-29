import assert from 'node:assert/strict'
import { test } from 'node:test'

async function sendBefore(message, post) {
  const { to, subject } = message
  if (typeof to !== 'string' || to.trim() === '') {
    throw new TypeError('Recipient is required')
  }

  function buildPayload(recipient, title) {
    return { to: recipient.trim(), subject: title ?? '(untitled)' }
  }

  const payload = buildPayload(to, subject)
  const send = async () => await post(payload)

  try {
    const receipt = await send()
    return receipt
  } catch (error) {
    if (error?.status === 503) {
      const receipt = await send()
      return receipt
    }
    throw error
  }
}

async function sendAfter({ to, subject }, post) {
  if (typeof to !== 'string' || to.trim() === '') {
    throw new TypeError('Recipient is required')
  }

  const payload = { to: to.trim(), subject: subject ?? '(untitled)' }
  try {
    return await post(payload)
  } catch (error) {
    if (error?.status !== 503) throw error
    // The transport uses 503 only when it has not accepted the message.
    return post(payload)
  }
}

const message = { to: ' alerts@example.test ', subject: 'Report ready' }
const payload = { to: 'alerts@example.test', subject: 'Report ready' }
const receipt = { id: 'notice-1' }

function transport(...outcomes) {
  const calls = []
  return {
    calls,
    async post(value) {
      calls.push(value)
      const outcome = outcomes[calls.length - 1]
      if (outcome instanceof Error) throw outcome
      return outcome
    },
  }
}

function unavailable() {
  return Object.assign(new Error('Transport unavailable'), { status: 503 })
}

const cases = {
  'trims the recipient and returns the original receipt': async (send) => {
    const { calls, post } = transport(receipt)
    assert.equal(await send(message, post), receipt)
    assert.deepEqual(calls, [payload])
  },
  'defaults an omitted or null subject': async (send) => {
    const { calls, post } = transport(receipt, receipt)
    await send({ to: message.to }, post)
    await send({ to: message.to, subject: null }, post)
    const untitled = { ...payload, subject: '(untitled)' }
    assert.deepEqual(calls, [untitled, untitled])
  },
  'preserves an explicitly empty subject': async (send) => {
    const { calls, post } = transport(receipt)
    await send({ ...message, subject: '' }, post)
    assert.deepEqual(calls, [{ ...payload, subject: '' }])
  },
  'rejects invalid recipients before calling the transport': async (send) => {
    const { calls, post } = transport(receipt)
    for (const to of [undefined, 42, '', '  ']) {
      await assert.rejects(send({ ...message, to }, post), {
        name: 'TypeError',
        message: 'Recipient is required',
      })
    }
    assert.deepEqual(calls, [])
  },
  'retries a transient failure with the same payload and returns the receipt': async (send) => {
    const { calls, post } = transport(unavailable(), receipt)
    assert.equal(await send(message, post), receipt)
    assert.deepEqual(calls, [payload, payload])
  },
  'stops after the second transient failure and exposes that failure': async (send) => {
    const secondFailure = unavailable()
    const { calls, post } = transport(unavailable(), secondFailure, receipt)
    await assert.rejects(send(message, post), (error) => error === secondFailure)
    assert.deepEqual(calls, [payload, payload])
  },
  'propagates a permanent transport failure with no retry': async (send) => {
    const failure = Object.assign(new Error('Transport refused delivery'), { status: 403 })
    const { calls, post } = transport(failure, receipt)
    await assert.rejects(send(message, post), (error) => error === failure)
    assert.deepEqual(calls, [payload])
  },
  'propagates an unexpected error with no retry': async (send) => {
    const failure = new Error('Transport adapter failed')
    const { calls, post } = transport(failure, receipt)
    await assert.rejects(send(message, post), (error) => error === failure)
    assert.deepEqual(calls, [payload])
  },
}

for (const send of [sendBefore, sendAfter]) {
  for (const [name, check] of Object.entries(cases)) {
    test(`${send.name} ${name}`, () => check(send))
  }
}
