# Hey Mac relay

Passes encrypted messages between the desk iPhone and the everyday iPhone.
Both connect outward, so neither needs a public address. Node 22 or newer, no
dependencies.

## Try it on this computer

```bash
cd relay && npm start
```

It listens on `127.0.0.1:8787`. Simulators reach it at `http://localhost:8787`.

To reach it from real iPhones on the same Wi-Fi:

```bash
cd relay && HOST=0.0.0.0 npm start
```

Then enter `http://<this computer's IP>:8787` on the desk under Settings →
Away from home. If the phones are already paired, pair them again. The companion learns the address from the pairing code. Plain
http is accepted only for addresses on a local network.

## Host it on a Linux server

Point a domain at the server, open ports 80 and 443, then:

```bash
cd relay && RELAY_HOST=relay.example.com docker compose up -d --build
```

Caddy gets the certificate. Check `https://relay.example.com/healthz`, then
enter `relay.example.com` on the desk.

Without Compose, run the image behind any HTTPS proxy. Set `TRUST_PROXY=1` so
rate limits see real addresses, and allow responses to take 60 seconds, since
phones hold a request open while waiting.

```bash
docker build -t hey-mac-relay relay
```

```bash
docker run -d --restart unless-stopped -p 127.0.0.1:8787:8787 -e TRUST_PROXY=1 -v heymac:/data hey-mac-relay
```

## Notifications

Messages always arrive while the companion is open. Waking a closed app needs
Apple's push service, and Apple only accepts pushes from whoever published the
app. So it depends on which app you run:

| App | Relay setting |
|---|---|
| App Store build | `PUSH_GATEWAY_URL=<the publisher's gateway>` |
| Built yourself under your own bundle ID | `PUSH=apns` with your own key |
| Local testing | `PUSH=mock`, which writes each push to `DATA_DIR/pushes` |
| No notifications | nothing, `PUSH` is `off` |

A gateway is this same program with `ROLE=gateway`. It turns a device token
into a sealed handle that expires in 90 days, stores nothing about devices, and
only ever sends two fixed sentences. A stranger's relay can't use it to show
its own text.

**There is no public gateway or relay yet.** The publisher has to host both
before an App Store release.

Running the gateway takes an APNs key (Apple Developer → Keys):

```bash
docker run -d --restart unless-stopped -p 127.0.0.1:8788:8787 -v heymac-gateway:/data -v ./AuthKey.p8:/key.p8:ro \
  -e ROLE=gateway -e PUSH=apns -e APNS_KEY_FILE=/key.p8 -e APNS_KEY_ID=… -e APNS_TEAM_ID=… -e APNS_TOPIC=Veikko.HeyMac \
  -e TRUST_PROXY=1 hey-mac-relay
```

Keep `/data`. It holds the key that seals handles. Replacing it stops pushes
until each companion opens the app again.

## Settings

| Variable | Default | |
|---|---|---|
| `PORT`, `HOST` | `8787`, `127.0.0.1` | The image listens on all interfaces |
| `DATA_DIR` | `./data` | Undelivered messages and pairings |
| `PUSH` | `off` | `off`, `mock`, `gateway` or `apns` |
| `PUSH_GATEWAY_URL` | | Implies `PUSH=gateway` |
| `ROLE` | | `gateway` turns mailboxes off |
| `TRUST_PROXY` | | `1` takes the client address from the last `X-Forwarded-For` entry |
| `HANDLE_KEY` | generated | 32 bytes, base64 |
| `APNS_KEY_FILE`, `APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_TOPIC` | | For `PUSH=apns` |

## What it stores and sees

One small file per pairing: hashed access tokens, the push handle, and messages
nobody has picked up. Messages leave on delivery or after seven days. A pairing
unused for 90 days is removed. Unpairing deletes the file at once.

It can see IP addresses, timing, message sizes, and whether a message should
notify. It can't read content or join a pairing. The keys come from the code on
the desk's screen, which never passes through here.

[How pairing and encryption work](../docs/PRODUCT_PLAN.md#pairing-and-encryption)

## Tests

```bash
cd relay && npm test
```

```bash
./ios/check-peer.sh
```

The second one runs the app's own Swift code against a real relay, with an
outage and a restart in the middle.
