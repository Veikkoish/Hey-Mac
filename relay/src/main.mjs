import { randomBytes } from 'node:crypto'
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { createRelay } from './server.mjs'
import { ApnsSender, Handles, MockSender } from './push.mjs'

const env = process.env
const dir = env.DATA_DIR ?? './data'
const mode = env.PUSH ?? (env.PUSH_GATEWAY_URL ? 'gateway' : 'off')
const need = name => {
  if (env[name]) return env[name]
  console.error(`PUSH=${mode} needs ${name}`)
  process.exit(1)
}

function handles() {
  if (env.HANDLE_KEY) return new Handles(Buffer.from(env.HANDLE_KEY, 'base64'))
  const file = join(dir, 'handle.key')
  mkdirSync(dir, { recursive: true, mode: 0o700 })
  if (!existsSync(file)) writeFileSync(file, randomBytes(32), { mode: 0o600 })
  return new Handles(readFileSync(file))
}

const options = { dir: join(dir, 'mailboxes'), trustProxy: env.TRUST_PROXY === '1', mailboxes: env.ROLE !== 'gateway' }
switch (mode) {
  case 'off': break
  case 'gateway': options.gateway = need('PUSH_GATEWAY_URL'); break
  case 'mock': {
    // Writes one file per push. `xcrun simctl push` accepts them as they are.
    const out = join(dir, 'pushes')
    mkdirSync(out, { recursive: true })
    let count = 0
    options.handles = handles()
    options.sender = new MockSender((device, body) => {
      const file = join(out, `${Date.now()}-${++count}.apns`)
      writeFileSync(file, JSON.stringify({ 'Simulator Target Bundle': env.APNS_TOPIC ?? 'Veikko.HeyMac', ...body }))
      console.log('Mock push written to', file)
    })
    break
  }
  case 'apns':
    options.handles = handles()
    options.sender = new ApnsSender({ key: readFileSync(need('APNS_KEY_FILE'), 'utf8'), keyId: need('APNS_KEY_ID'),
                                      teamId: need('APNS_TEAM_ID'), topic: need('APNS_TOPIC') })
    break
  default:
    console.error('PUSH must be off, mock, gateway or apns')
    process.exit(1)
}

const server = createRelay(options)
const port = Number(env.PORT ?? 8787)
server.listen(port, env.HOST ?? '127.0.0.1', () => {
  console.log(`Hey Mac ${options.mailboxes ? 'relay' : 'push gateway'} on ${env.HOST ?? '127.0.0.1'}:${port}, push ${mode}`)
})
for (const signal of ['SIGINT', 'SIGTERM']) {
  process.on(signal, () => {
    server.close(() => process.exit(0))
    server.closeAllConnections()
  })
}
