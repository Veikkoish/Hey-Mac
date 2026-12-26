import { createHash, randomBytes, timingSafeEqual } from 'node:crypto'
import http from 'node:http'
import { Store } from './store.mjs'
import { ALERTS, Gone, payload, sendThroughGateway } from './push.mjs'

const MAX_BODY = 96 * 1024
const token = bytes => randomBytes(bytes).toString('base64url')
const hash = text => createHash('sha256').update(text).digest('base64url')

function same(a, b) {
  const x = Buffer.from(a ?? ''), y = Buffer.from(b ?? '')
  return x.length === y.length && x.length > 0 && timingSafeEqual(x, y)
}

class Refusal extends Error {
  constructor(status, code) { super(code); this.status = status }
}

/// Fixed-window counters. Good enough to stop loops and casual abuse.
class Limiter {
  counts = new Map()
  allow(key, limit, windowMs, now) {
    let entry = this.counts.get(key)
    if (!entry || entry.until <= now) this.counts.set(key, entry = { n: 0, until: now + windowMs })
    return ++entry.n <= limit
  }
  sweep(now) { for (const [key, entry] of this.counts) if (entry.until <= now) this.counts.delete(key) }
}

/**
 * dir: folder for mailboxes, omit to keep them in memory
 * sender + handles: act as a push gateway
 * gateway: URL of someone else's push gateway
 * mailboxes: false runs the gateway alone
 */
export function createRelay({ dir, sender, handles, gateway, mailboxes = true, trustProxy = false,
  pairingMs = 10 * 60_000, messageMs = 7 * 86400_000, idleMs = 90 * 86400_000,
  pushDelayMs = 3000, maxQueue = 200, now = Date.now, log = console.error } = {}) {
  const store = new Store(dir)
  const limits = new Limiter()
  const waiting = new Map() // "mailbox:role" -> Set of wake functions
  const seen = new Map()
  const timers = new Set()
  const ownPush = Boolean(sender && handles)

  const wake = (id, role) => { for (const go of [...waiting.get(id + ':' + role) ?? []]) go() }
  const other = role => role === 'desk' ? 'companion' : 'desk'

  function remove(id) {
    store.remove(id)
    for (const role of ['desk', 'companion']) { wake(id, role); seen.delete(id + ':' + role) }
  }

  function limit(key, count, windowMs) {
    if (!limits.allow(key, count, windowMs, now())) throw new Refusal(429, 'slow_down')
  }

  // The same answer for an unknown mailbox and a wrong token gives nothing away.
  function open(request, id) {
    const box = store.boxes.get(id)
    const given = hash((request.headers.authorization ?? '').replace(/^Bearer /, ''))
    const role = box && ['desk', 'companion'].find(name => same(box.tokens[name], given))
    if (!role) throw new Refusal(404, 'no_mailbox')
    const time = now()
    seen.set(id + ':' + role, time)
    if (time - box.active > 3600_000) { box.active = time; store.save(box) }
    return { box, role }
  }

  function enqueue(box, to, message) {
    if (box.queue[to].length >= maxQueue) throw new Refusal(507, 'queue_full')
    const n = ++box.last
    box.queue[to].push({ n, at: now(), ...message })
    store.save(box)
    wake(box.id, to)
    return n
  }

  async function push(id, to, message) {
    const box = store.boxes.get(id)
    const handle = box?.push[to]
    if (!handle || !box.queue[to].some(item => item.n === message.n)) return
    try {
      if (ownPush) await deliver(handle, message.notify, message.data)
      else if (gateway) await sendThroughGateway(gateway, handle, message.notify, message.data)
    } catch (error) {
      if (error instanceof Gone && box.push[to] === handle) {
        delete box.push[to]
        if (store.boxes.has(id)) store.save(box)
      } else log('Push failed:', error.message)
    }
  }

  async function deliver(handle, kind, box) {
    if (!limits.allow('push:' + hash(handle), 60, 3600_000, now())) throw new Refusal(429, 'slow_down')
    await sender.send(handles.open(handle), payload(kind, box))
  }

  const text = (value, max, pattern = /^[A-Za-z0-9_-]+$/) => {
    if (typeof value !== 'string' || !value || value.length > max || !pattern.test(value)) throw new Refusal(400, 'bad_request')
    return value
  }

  async function route(request, body, address) {
    const url = new URL(request.url, 'http://relay')
    const parts = url.pathname.split('/').filter(Boolean)
    const key = request.method + ' ' + parts.map((part, i) => i === 2 && parts[1] === 'mailboxes' ? ':id' : part).join('/')
    const id = parts[2]

    if (key === 'GET healthz') return [200, { ok: true }]
    if (key === 'GET v1/info') return [200, { version: 1, mailboxes, push: ownPush ? 'here' : gateway ?? null }]

    if (ownPush && key === 'POST v1/push/register') {
      limit('register:' + address, 60, 3600_000)
      const device = { token: text(body.token, 200, /^[0-9a-f]+$/i),
                       environment: text(body.environment, 11, /^(production|development)$/) }
      return [200, { handle: handles.seal(device, now()) }]
    }
    if (ownPush && key === 'POST v1/push/send') {
      if (!Object.hasOwn(ALERTS, body.kind)) throw new Refusal(400, 'bad_request')
      try {
        await deliver(text(body.handle, 1000), body.kind, body.box)
      } catch (error) {
        if (error instanceof Gone) throw new Refusal(410, 'gone')
        if (error instanceof Refusal) throw error
        log('Push failed:', error.message)
        throw new Refusal(502, 'push_failed')
      }
      return [202, {}]
    }
    if (!mailboxes) throw new Refusal(404, 'not_found')

    if (key === 'POST v1/mailboxes') {
      limit('create:' + address, 30, 3600_000)
      const access = token(32)
      const box = { id: token(16), created: now(), active: now(), join: text(body.join, 64), attempts: 0, last: 0,
                    tokens: { desk: hash(access) }, push: {}, queue: { desk: [], companion: [] } }
      store.save(box)
      return [201, { id: box.id, token: access, expires: box.created + pairingMs }]
    }
    if (key === 'POST v1/mailboxes/:id/join') {
      limit('join:' + address, 60, 3600_000)
      const box = store.boxes.get(id)
      if (!box) throw new Refusal(404, 'no_mailbox')
      if (box.tokens.companion) throw new Refusal(409, 'already_paired')
      if (now() - box.created > pairingMs || box.attempts >= 10) throw new Refusal(410, 'code_expired')
      if (!same(box.join, hash(text(body.token, 100)))) {
        box.attempts++
        store.save(box)
        throw new Refusal(403, 'wrong_code')
      }
      const hello = text(body.hello, 4000)
      const access = token(32)
      box.tokens.companion = hash(access)
      delete box.join
      seen.set(id + ':companion', now())
      enqueue(box, 'desk', { hello })
      return [200, { token: access }]
    }

    if (!key.includes('mailboxes/:id')) throw new Refusal(404, 'not_found')
    const { box, role } = open(request, id)
    switch (key.replace('v1/mailboxes/:id', '')) {
      case 'DELETE ':
        remove(id)
        return [200, {}]
      case 'POST /messages': {
        limit('send:' + id, 120, 60_000)
        const to = other(role)
        if (!box.tokens[to]) throw new Refusal(409, 'not_paired')
        const data = text(body.data, 88_000)
        const notify = body.notify == null ? undefined : body.notify
        if (notify !== undefined && !Object.hasOwn(ALERTS, notify)) throw new Refusal(400, 'bad_request')
        const n = enqueue(box, to, { data, notify })
        if (notify && box.push[to]) {
          // A suspended app can leave its connection open. Trust an
          // acknowledgement, not a socket.
          const listening = waiting.get(id + ':' + to)?.size || now() - (seen.get(id + ':' + to) ?? 0) < 1000
          const timer = setTimeout(() => {
            timers.delete(timer)
            push(id, to, { n, data, notify })
          }, listening ? pushDelayMs : 0)
          timers.add(timer)
        }
        return [202, { n }]
      }
      case 'GET /messages': {
        const after = Number(url.searchParams.get('after') ?? 0)
        const wait = Math.min(Math.max(Number(url.searchParams.get('wait') ?? 0), 0), 55)
        if (!Number.isSafeInteger(after) || after < 0 || Number.isNaN(wait)) throw new Refusal(400, 'bad_request')
        if (box.queue[role].some(item => item.n <= after)) {
          box.queue[role] = box.queue[role].filter(item => item.n > after)
          store.save(box)
        }
        if (!box.queue[role].length && wait) await hold(id + ':' + role, wait * 1000, request)
        if (!store.boxes.has(id)) throw new Refusal(404, 'no_mailbox')
        seen.set(id + ':' + role, now())
        const peer = id + ':' + other(role)
        const messages = box.queue[role].slice(0, 20).map(({ n, at, hello, data }) => ({ n, at, hello, data }))
        return [200, { messages, paired: Boolean(box.tokens.companion),
                       peerOnline: Boolean(waiting.get(peer)?.size) || now() - (seen.get(peer) ?? 0) < 40_000 }]
      }
      case 'PUT /push':
        box.push[role] = text(body.handle, 1000)
        store.save(box)
        return [200, {}]
      case 'DELETE /push':
        delete box.push[role]
        store.save(box)
        return [200, {}]
    }
    throw new Refusal(404, 'not_found')
  }

  function hold(key, ms, request) {
    return new Promise(resolve => {
      const set = waiting.get(key) ?? new Set()
      waiting.set(key, set)
      const done = () => {
        clearTimeout(timer)
        set.delete(done)
        if (!set.size && waiting.get(key) === set) waiting.delete(key)
        request.socket.off('close', done)
        resolve()
      }
      const timer = setTimeout(done, ms)
      set.add(done)
      request.socket.once('close', done)
    })
  }

  function sweep() {
    const time = now()
    limits.sweep(time)
    for (const box of [...store.boxes.values()]) {
      if (!box.tokens.companion && time - box.created > pairingMs) { remove(box.id); continue }
      if (time - box.active > idleMs) { remove(box.id); continue }
      for (const role of ['desk', 'companion']) {
        const kept = box.queue[role].filter(item => time - item.at < messageMs)
        if (kept.length !== box.queue[role].length) { box.queue[role] = kept; store.save(box) }
      }
    }
  }

  async function read(request) {
    if (request.method === 'GET' || request.method === 'DELETE') return {}
    const chunks = []
    let size = 0
    for await (const chunk of request) {
      size += chunk.length
      if (size > MAX_BODY) throw new Refusal(413, 'too_large')
      chunks.push(chunk)
    }
    try {
      const body = JSON.parse(Buffer.concat(chunks))
      if (body && typeof body === 'object' && !Array.isArray(body)) return body
    } catch {}
    throw new Refusal(400, 'bad_request')
  }

  const server = http.createServer(async (request, response) => {
    let status, body
    try {
      const forwarded = trustProxy && request.headers['x-forwarded-for']?.split(',').at(-1).trim()
      ;[status, body] = await route(request, await read(request), forwarded || request.socket.remoteAddress)
    } catch (error) {
      if (!(error instanceof Refusal)) log('Request failed:', error.message)
      status = error.status ?? 500
      body = { error: error instanceof Refusal ? error.message : 'server_error' }
    }
    if (response.destroyed) return
    const text = JSON.stringify(body)
    response.writeHead(status, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(text),
                                 'cache-control': 'no-store', ...(status === 413 && { connection: 'close' }) })
    response.end(text)
  })
  server.requestTimeout = 20_000
  server.keepAliveTimeout = 65_000

  const interval = setInterval(sweep, 60_000)
  interval.unref()
  server.on('close', () => {
    clearInterval(interval)
    for (const timer of timers) clearTimeout(timer)
  })
  return Object.assign(server, { store, sweep })
}
