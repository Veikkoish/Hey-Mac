import { createCipheriv, createDecipheriv, createPrivateKey, randomBytes, sign } from 'node:crypto'
import http2 from 'node:http2'

// The gateway chooses the words. A stranger's relay can trigger one of these
// at most, never its own text. Keep them free of personal content.
export const ALERTS = {
  item: 'Your desk sent something. Open to see it.',
  timer: 'A timer on your desk finished.'
}

/// APNs refused the token for good. The app must register again.
export class Gone extends Error {}

export function payload(kind, box) {
  const body = {
    aps: {
      alert: { title: 'Hey Mac', body: ALERTS[kind] },
      sound: 'default',
      'thread-id': 'desk',
      'mutable-content': 1
    }
  }
  // Ciphertext for a future notification extension. APNs allows 4096 bytes in all.
  if (typeof box === 'string' && box.length <= 3000) body.box = box
  return body
}

/// Handles carry the sealed device token, so the gateway keeps no database
/// and relays never learn a token they could correlate.
export class Handles {
  constructor(key, days = 90) {
    if (key.length !== 32) throw new Error('HANDLE_KEY must be 32 bytes, base64')
    this.key = key
    this.life = days * 86400_000
  }

  seal(device, now = Date.now()) {
    const iv = randomBytes(12)
    const cipher = createCipheriv('aes-256-gcm', this.key, iv)
    const text = JSON.stringify({ ...device, expires: now + this.life })
    const sealed = Buffer.concat([cipher.update(text, 'utf8'), cipher.final()])
    return Buffer.concat([iv, cipher.getAuthTag(), sealed]).toString('base64url')
  }

  open(handle, now = Date.now()) {
    try {
      const raw = Buffer.from(handle, 'base64url')
      const decipher = createDecipheriv('aes-256-gcm', this.key, raw.subarray(0, 12), { authTagLength: 16 })
      decipher.setAuthTag(raw.subarray(12, 28))
      const device = JSON.parse(Buffer.concat([decipher.update(raw.subarray(28)), decipher.final()]))
      if (device.expires > now) return device
    } catch {}
    throw new Gone('handle')
  }
}

/// Records what would have been sent. For tests and local runs.
export class MockSender {
  sent = []
  constructor(onSend = () => {}) { this.onSend = onSend }
  async send(device, body) {
    this.sent.push({ device, body })
    await this.onSend(device, body)
  }
}

export class ApnsSender {
  sessions = new Map()

  constructor({ key, keyId, teamId, topic, hosts }) {
    this.key = createPrivateKey(key)
    Object.assign(this, { keyId, teamId, topic })
    this.hosts = hosts ?? {
      production: 'https://api.push.apple.com',
      development: 'https://api.sandbox.push.apple.com'
    }
  }

  // Apple accepts a token for an hour and refuses refreshes under 20 minutes apart.
  bearer(now = Date.now()) {
    if (!this.jwt || now - this.issued > 45 * 60_000) {
      const part = value => Buffer.from(JSON.stringify(value)).toString('base64url')
      const text = part({ alg: 'ES256', kid: this.keyId }) + '.' + part({ iss: this.teamId, iat: Math.floor(now / 1000) })
      this.jwt = text + '.' + sign('sha256', Buffer.from(text), { key: this.key, dsaEncoding: 'ieee-p1363' }).toString('base64url')
      this.issued = now
    }
    return this.jwt
  }

  session(host) {
    let session = this.sessions.get(host)
    if (!session || session.closed || session.destroyed) {
      session = http2.connect(host)
      session.on('error', () => session.destroy())
      session.on('goaway', () => session.close())
      session.unref()
      this.sessions.set(host, session)
    }
    return session
  }

  send(device, body) {
    return new Promise((resolve, reject) => {
      const request = this.session(this.hosts[device.environment]).request({
        ':method': 'POST',
        ':path': '/3/device/' + device.token,
        authorization: 'bearer ' + this.bearer(),
        'apns-topic': this.topic,
        'apns-push-type': 'alert',
        'apns-priority': '10',
        'apns-expiration': String(Math.floor(Date.now() / 1000) + 86400)
      })
      let status = 0
      let text = ''
      request.setEncoding('utf8')
      request.setTimeout(10_000, () => request.close(http2.constants.NGHTTP2_CANCEL))
      request.on('response', headers => { status = headers[':status'] })
      request.on('data', chunk => { text += chunk })
      request.on('error', reject)
      request.on('close', () => {
        if (status === 200) return resolve()
        let reason = 'NoResponse'
        try { reason = JSON.parse(text).reason } catch {}
        reject(status === 410 || reason === 'BadDeviceToken' ? new Gone(reason) : new Error(`APNs ${status} ${reason}`))
      })
      request.end(JSON.stringify(body))
    })
  }

  close() { for (const session of this.sessions.values()) session.close() }
}

/// A relay without its own APNs key hands the sealed handle to the publisher.
export async function sendThroughGateway(gateway, handle, kind, box) {
  const response = await fetch(new URL('/v1/push/send', gateway), {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ handle, kind, box: box.length <= 3000 ? box : undefined }),
    redirect: 'error',
    signal: AbortSignal.timeout(10_000)
  })
  if (response.status === 410) throw new Gone('gateway')
  if (!response.ok) throw new Error('Gateway answered ' + response.status)
}
