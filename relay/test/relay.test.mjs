import assert from 'node:assert/strict'
import { createHash, randomBytes } from 'node:crypto'
import { mkdtempSync, readdirSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { createRelay } from '../src/server.mjs'
import { Handles, MockSender } from '../src/push.mjs'

const hash = text => createHash('sha256').update(text).digest('base64url')
const pause = ms => new Promise(resolve => setTimeout(resolve, ms))

async function start(t, options = {}) {
  const server = createRelay({ log: () => {}, ...options })
  await new Promise(resolve => server.listen(options.port ?? 0, '127.0.0.1', resolve))
  const stop = () => new Promise(resolve => { server.close(resolve); server.closeAllConnections() })
  t.after(stop)
  const base = `http://127.0.0.1:${server.address().port}`
  const call = async (method, path, { token, body, headers } = {}) => {
    const response = await fetch(base + path, {
      method, body: body === undefined ? undefined : typeof body === 'string' ? body : JSON.stringify(body),
      headers: { ...(token && { authorization: 'Bearer ' + token }), ...headers }
    })
    return { status: response.status, ...await response.json() }
  }
  return { server, call, base, stop }
}

async function pair(call) {
  const code = randomBytes(32).toString('base64url')
  const desk = await call('POST', '/v1/mailboxes', { body: { join: hash(code) } })
  assert.equal(desk.status, 201)
  const path = '/v1/mailboxes/' + desk.id
  const phone = await call('POST', path + '/join', { body: { token: code, hello: 'aGk' } })
  assert.equal(phone.status, 200)
  const hello = await call('GET', path + '/messages', { token: desk.token })
  assert.equal(hello.messages[0].hello, 'aGk')
  return { path, code, desk: desk.token, phone: phone.token, after: hello.messages[0].n }
}

test('messages arrive once acknowledged in order, in both directions', async t => {
  const { call } = await start(t)
  const p = await pair(call)
  for (const data of ['one', 'two']) assert.equal((await call('POST', p.path + '/messages', { token: p.desk, body: { data } })).status, 202)
  const first = await call('GET', p.path + '/messages', { token: p.phone })
  assert.deepEqual(first.messages.map(m => m.data), ['one', 'two'])
  const again = await call('GET', p.path + '/messages', { token: p.phone })
  assert.equal(again.messages.length, 2, 'unacknowledged messages are kept')
  const rest = await call('GET', `${p.path}/messages?after=${first.messages[0].n}`, { token: p.phone })
  assert.deepEqual(rest.messages.map(m => m.data), ['two'])
  await call('POST', p.path + '/messages', { token: p.phone, body: { data: 'back' } })
  const back = await call('GET', `${p.path}/messages?after=${p.after}`, { token: p.desk })
  assert.deepEqual(back.messages.map(m => m.data), ['back'])
  assert.equal(back.peerOnline, true)
})

test('a waiting request returns as soon as a message arrives', async t => {
  const { call } = await start(t)
  const p = await pair(call)
  const began = Date.now()
  const waiting = call('GET', p.path + '/messages?wait=20', { token: p.phone })
  await pause(100)
  await call('POST', p.path + '/messages', { token: p.desk, body: { data: 'now' } })
  assert.equal((await waiting).messages[0].data, 'now')
  assert.ok(Date.now() - began < 5000)
})

test('one phone per code, with limited guesses and time', async t => {
  let time = 1_000_000
  const { call, server } = await start(t, { now: () => time })
  const p = await pair(call)
  assert.equal((await call('POST', p.path + '/join', { body: { token: p.code, hello: 'x' } })).status, 409)

  const code = 'secret'
  const guess = await call('POST', '/v1/mailboxes', { body: { join: hash(code) } })
  for (let i = 0; i < 10; i++) assert.equal((await call('POST', `/v1/mailboxes/${guess.id}/join`, { body: { token: 'no' + i, hello: 'x' } })).status, 403)
  assert.equal((await call('POST', `/v1/mailboxes/${guess.id}/join`, { body: { token: code, hello: 'x' } })).error, 'code_expired')

  const late = await call('POST', '/v1/mailboxes', { body: { join: hash(code) } })
  time += 10 * 60_000 + 1
  assert.equal((await call('POST', `/v1/mailboxes/${late.id}/join`, { body: { token: code, hello: 'x' } })).error, 'code_expired')
  server.sweep()
  assert.equal(server.store.boxes.size, 1, 'expired codes disappear, pairings stay')
})

test('outsiders cannot read, send or tell mailboxes apart', async t => {
  const { call } = await start(t)
  const p = await pair(call), q = await pair(call)
  for (const [path, token] of [[p.path, q.desk], [p.path, undefined], [p.path, 'x'], ['/v1/mailboxes/missing', p.desk]]) {
    for (const [method, tail, body] of [['GET', '/messages'], ['POST', '/messages', { data: 'x' }], ['DELETE', ''], ['PUT', '/push', { handle: 'x' }]]) {
      assert.deepEqual(await call(method, path + tail, { token, body }), { status: 404, error: 'no_mailbox' })
    }
  }
})

test('bad and oversized input is refused', async t => {
  const { call } = await start(t, { maxQueue: 2 })
  const p = await pair(call)
  const send = body => call('POST', p.path + '/messages', { token: p.desk, body })
  assert.equal((await send('nonsense')).status, 400)
  assert.equal((await send('null')).status, 400)
  assert.equal((await send({ data: 5 })).status, 400)
  assert.equal((await send({ data: 'x', notify: 'constructor' })).status, 400)
  assert.equal((await send({ data: 'x'.repeat(100_000) })).status, 413)
  assert.equal((await call('GET', p.path + '/messages?after=-1', { token: p.desk })).status, 400)
  await send({ data: 'a' }); await send({ data: 'b' })
  assert.equal((await send({ data: 'c' })).error, 'queue_full')
})

test('unpairing wakes the other phone and leaves nothing behind', async t => {
  const dir = mkdtempSync(join(tmpdir(), 'relay-'))
  t.after(() => rmSync(dir, { recursive: true }))
  const { call } = await start(t, { dir })
  const p = await pair(call)
  const waiting = call('GET', p.path + '/messages?wait=20', { token: p.phone })
  await pause(50)
  assert.equal((await call('DELETE', p.path, { token: p.desk })).status, 200)
  assert.equal((await waiting).error, 'no_mailbox')
  assert.deepEqual(readdirSync(dir), [])
})

test('pairings and undelivered messages survive a restart, tokens are hashed', async t => {
  const dir = mkdtempSync(join(tmpdir(), 'relay-'))
  t.after(() => rmSync(dir, { recursive: true }))
  const one = await start(t, { dir })
  const p = await pair(one.call)
  await one.call('POST', p.path + '/messages', { token: p.desk, body: { data: 'kept' } })
  await one.stop()
  const file = readFileSync(join(dir, readdirSync(dir)[0]), 'utf8')
  for (const secret of [p.desk, p.phone, p.code]) assert.ok(!file.includes(secret))
  const two = await start(t, { dir })
  assert.equal((await two.call('GET', p.path + '/messages', { token: p.phone })).messages[0].data, 'kept')
})

test('old messages and idle mailboxes expire', async t => {
  let time = 1_000_000
  const { call, server } = await start(t, { now: () => time })
  const p = await pair(call)
  await call('POST', p.path + '/messages', { token: p.desk, body: { data: 'old' } })
  time += 8 * 86400_000
  server.sweep()
  assert.equal((await call('GET', p.path + '/messages', { token: p.phone })).messages.length, 0)
  time += 91 * 86400_000
  server.sweep()
  assert.equal(server.store.boxes.size, 0)
})

test('push goes out only when the phone did not pick the message up', async t => {
  const sender = new MockSender()
  const { call } = await start(t, { sender, handles: new Handles(randomBytes(32)), pushDelayMs: 150 })
  const p = await pair(call)
  const { handle } = await call('POST', '/v1/push/register', { body: { token: 'ab12', environment: 'development' } })
  assert.ok(!handle.includes('ab12'))
  await call('PUT', p.path + '/push', { token: p.phone, body: { handle } })

  // Reading: fetched and acknowledged at once.
  const waiting = call('GET', p.path + '/messages?wait=5', { token: p.phone })
  await pause(50)
  await call('POST', p.path + '/messages', { token: p.desk, body: { data: 'seen', notify: 'item' } })
  const n = (await waiting).messages[0].n
  const next = call('GET', `${p.path}/messages?after=${n}&wait=1`, { token: p.phone })
  await pause(300)
  assert.equal(sender.sent.length, 0)
  await next

  // Suspended with the socket still open: delivered but never acknowledged.
  const stale = call('GET', `${p.path}/messages?after=${n}&wait=5`, { token: p.phone })
  await pause(50)
  await call('POST', p.path + '/messages', { token: p.desk, body: { data: 'cipher', notify: 'timer' } })
  await stale
  await pause(300)
  assert.equal(sender.sent.length, 1)
  assert.equal(sender.sent[0].device.token, 'ab12')
  assert.equal(sender.sent[0].body.aps.alert.body, 'A timer on your desk finished.')
  assert.equal(sender.sent[0].body.box, 'cipher')

  // Without notify nothing is pushed.
  await call('POST', p.path + '/messages', { token: p.desk, body: { data: 'quiet' } })
  await pause(250)
  assert.equal(sender.sent.length, 1)
})
