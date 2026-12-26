import assert from 'node:assert/strict'
import { createHash, generateKeyPairSync, randomBytes, verify } from 'node:crypto'
import http2 from 'node:http2'
import { test } from 'node:test'
import { createRelay } from '../src/server.mjs'
import { ApnsSender, Gone, Handles, MockSender, payload } from '../src/push.mjs'

const listen = server => new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(`http://127.0.0.1:${server.address().port}`)))
const post = async (url, body, token, method = 'POST') => {
  const response = await fetch(url, { method, body: JSON.stringify(body), headers: token ? { authorization: 'Bearer ' + token } : {} })
  return { status: response.status, ...await response.json() }
}
const until = async check => { for (let i = 0; i < 100 && !check(); i++) await new Promise(r => setTimeout(r, 20)); assert.ok(check()) }

test('handles expire, resist tampering and other keys', () => {
  const key = randomBytes(32), handles = new Handles(key, 1)
  const handle = handles.seal({ token: 'ff', environment: 'production' }, 1000)
  assert.equal(handles.open(handle, 2000).token, 'ff')
  assert.throws(() => handles.open(handle, 1000 + 86400_000), Gone)
  const changed = Buffer.from(handle, 'base64url'); changed[30] ^= 1
  assert.throws(() => handles.open(changed.toString('base64url'), 2000), Gone)
  assert.throws(() => new Handles(randomBytes(32)).open(handle, 2000), Gone)
  assert.throws(() => handles.open('', 2000), Gone)
})

test('payload stays under the APNs limit and never contains readable content', () => {
  assert.ok(Buffer.byteLength(JSON.stringify(payload('item', 'x'.repeat(3000)))) < 4096)
  assert.equal(payload('item', 'x'.repeat(3001)).box, undefined)
})

test('a self-hosted relay pushes through a separate gateway and forgets dead devices', async t => {
  let dead = false
  const sender = new MockSender(() => { if (dead) throw new Gone('Unregistered') })
  const gateway = createRelay({ sender, handles: new Handles(randomBytes(32)), mailboxes: false, log: () => {} })
  const gatewayURL = await listen(gateway)
  const relay = createRelay({ gateway: gatewayURL, log: () => {} })
  const base = await listen(relay)
  t.after(() => { for (const s of [relay, gateway]) { s.close(); s.closeAllConnections() } })

  const info = await (await fetch(base + '/v1/info')).json()
  assert.equal(info.push, gatewayURL)
  assert.equal((await post(gatewayURL + '/v1/mailboxes', { join: 'x' })).status, 404, 'a gateway hosts no mailboxes')
  const { handle } = await post(info.push + '/v1/push/register', { token: 'c0de', environment: 'production' })

  const code = 'code'
  const desk = await post(base + '/v1/mailboxes', { join: createHash('sha256').update(code).digest('base64url') })
  const path = `${base}/v1/mailboxes/${desk.id}`
  const phone = await post(path + '/join', { token: code, hello: 'x' })
  // Look idle: activity in the last second counts as listening.
  await post(path + '/push', { handle }, phone.token, 'PUT')
  await new Promise(r => setTimeout(r, 1050))
  await post(path + '/messages', { data: 'cipher', notify: 'item' }, desk.token)
  await until(() => sender.sent.length === 1)
  assert.deepEqual(sender.sent[0].device.token, 'c0de')

  dead = true
  await post(path + '/messages', { data: 'cipher', notify: 'item' }, desk.token)
  await until(() => sender.sent.length === 2)
  await until(() => !relay.store.boxes.get(desk.id).push.companion)
  assert.equal((await post(gatewayURL + '/v1/push/send', { handle, kind: 'made up' })).status, 400)
  assert.equal((await post(gatewayURL + '/v1/push/send', { handle: 'junk', kind: 'item' })).status, 410)
})

test('APNs requests carry valid tokens and map failures', async t => {
  const { privateKey, publicKey } = generateKeyPairSync('ec', { namedCurve: 'P-256' })
  const requests = []
  const apple = http2.createServer()
  apple.on('stream', (stream, headers) => {
    let body = ''
    stream.on('data', chunk => { body += chunk })
    stream.on('end', () => {
      requests.push({ headers, body: JSON.parse(body) })
      const bad = headers[':path'].endsWith('bad'), gone = headers[':path'].endsWith('gone'), busy = headers[':path'].endsWith('busy')
      stream.respond({ ':status': bad ? 400 : gone ? 410 : busy ? 503 : 200 })
      stream.end(bad ? '{"reason":"BadDeviceToken"}' : gone ? '{"reason":"Unregistered"}' : busy ? '{"reason":"Shutdown"}' : '')
    })
  })
  const host = await listen(apple)
  const sender = new ApnsSender({ key: privateKey.export({ type: 'pkcs8', format: 'pem' }), keyId: 'KEY', teamId: 'TEAM',
                                  topic: 'app.id', hosts: { development: host } })
  t.after(() => { sender.close(); apple.close() })
  const send = token => sender.send({ token, environment: 'development' }, payload('item'))
  await send('ok')
  const { headers, body } = requests[0]
  assert.equal(headers[':path'], '/3/device/ok')
  assert.equal(headers['apns-topic'], 'app.id')
  assert.equal(headers['apns-push-type'], 'alert')
  assert.equal(body.aps.alert.title, 'Hey Mac')
  const [head, claims, signature] = headers.authorization.replace('bearer ', '').split('.')
  assert.ok(verify('sha256', Buffer.from(head + '.' + claims), { key: publicKey, dsaEncoding: 'ieee-p1363' }, Buffer.from(signature, 'base64url')))
  assert.equal(JSON.parse(Buffer.from(claims, 'base64url')).iss, 'TEAM')
  await assert.rejects(send('bad'), Gone)
  await assert.rejects(send('gone'), Gone)
  await assert.rejects(send('busy'), error => !(error instanceof Gone) && /503/.test(error.message))
  assert.equal(sender.bearer(), sender.bearer(Date.now() + 1000))
})
