# Two-role app plan · 24 December 2026

Turn the desk prototype into an open-source app people run with their own API
keys. One binary, two roles: **desk** (the face) and **companion** (chat and
notifications on an everyday iPhone). Work happens on `app-store-roles`.
[UX drafts](ux/README.md) · [relay and self-hosting](../relay/README.md) ·
[review and commit rules](IMPLEMENTATION_PLAN.md#milestone-review-and-fixes)

## Phases

| | Phase | Done when |
|---|---|---|
| A | Plan and UX drafts | Information architecture, flows and mockups for every state survive an independent usability review |
| B | Brain, keys, consent | UI talks only to `Brain`. Replies stream. Keys live in Keychain. A Release build contains no key |
| C | Relay | Node server with tests, Dockerfile, push gateway and mock sender. Swift crypto passes against the real server |
| D | Roles, setup, settings, desk layouts | Both roles set up from first launch. Shell mode passes the existing suite unchanged in behavior |
| E | Companion | Chat, past chats, inbox, pairing, notifications. The desk sends results through the relay |
| F | Two simulators | Pair, message, disconnect, reconnect and unpair against a local relay |
| G | Screenshot review | High and medium findings fixed on the real screens |

If time runs short, keep this slice: setup → pair → desk sends a result →
companion receives it, with a verified key-free Release build.

## Decisions

Decisions made without Veikko. Each is worth a second look.

1. **The companion runs its own brain with its own key.** Chat keeps working
   when the desk is off. The alternative, routing chat through the desk, needs
   both devices online. A remote brain can still be added later.
2. **A key can travel from companion to desk after pairing**, end-to-end
   encrypted and only when the user taps the button. Typing a long key on a
   phone inside a printed shell is miserable.
3. **No key file at all.** The generated `Secrets.plist` and its build phase are
   gone from every configuration, so nothing can leak into a Release build.
   Debug runs may import `ios/.env` through launch variables, opt-in only.
4. **Only requested results, links and finished timers leave the desk.** No
   transcripts, matching the Phase 3 rule.
5. **Notification text is generic.** Apple and the push gateway would see
   anything else, and App Review 4.5.4 forbids sensitive content in pushes.
   The payload has room for ciphertext so a notification service extension can
   show real text later.
6. **Relay is dependency-free Node with long polling.** Nothing to audit or
   update except Node. Works through ordinary reverse proxies.
7. **Pushover stays in Debug builds only**, for Veikko's current setup.
8. **Models stay as they are** (Haiku 4.5, Sonnet 4.6 for harder requests).
   Newer Claude models reject the forced tool choice that place search uses.
9. **There is no default relay.** Someone has to host one. `Brand.swift` has the
   slot. Until it is filled, desk setup asks for a relay address.
10. **On the desk, allowing an approval takes a touch.** Anyone can say “no”, but
    a television could say “yes”.

## Architecture

```
Desk view ─ AssistantViewModel ─┐                  ┌─ ClaudeBrain (today)
                                ├─ Brain protocol ─┤
Companion ─ ChatViewModel ──────┘                  └─ remote agent (later)

Desk ─ PeerLink ══ encrypted ══ relay ══ encrypted ══ PeerLink ─ Companion
                                  └─ push gateway ─ APNs ─┘
```

`Brain` takes a request (text, history, spoken or chat style) and returns a
cancellable stream of status, text, links, approval requests and a final reply.
Failures end the stream with a typed error. Tools, prompts and providers stay
behind it. Consent and keys are checked where a brain is made, not in views.

### Pairing and encryption

The desk creates a mailbox and shows a QR code with the relay address, mailbox
ID, its X25519 public key and a random 32-byte secret. The companion joins with
a token derived from the secret and proves knowledge of the secret over both
public keys, so a malicious relay cannot swap keys. Codes last ten minutes and
admit one phone. Each direction has its own HKDF key. Messages use
ChaCha20-Poly1305 with mailbox, sender and sequence number authenticated.
Receivers reject repeated or older sequence numbers.

The relay sees IP addresses, timing, message sizes, which mailbox is active and
whether a message should notify. It stores hashed access tokens and undelivered
ciphertext for up to seven days. Keys do not rotate within a pairing: someone
who extracts a device's Keychain could read recorded traffic. Pair again to
get new keys.

### Push in an open-source app

APNs accepts pushes for a bundle ID only from the team that owns it. A
self-hosted relay therefore cannot push to the App Store build directly.

- The publisher runs a small **gateway** holding the APNs key. The app gives it
  the device token and gets back a sealed, expiring handle. The gateway stores
  nothing. Relays send that handle and never see the device token.
- The gateway sends one of two fixed texts (something arrived, or a timer finished), so a stranger's relay cannot use it to show
  arbitrary messages. It is rate limited per handle.
- Someone who builds the app under their own bundle ID uses their own key and
  runs relay and gateway as one process.
- Without push, messages still arrive whenever the companion is open.

## Not now

Web app, accounts, OAuth, payments, MCP, OpenClaw and Claude Code connections.
The name stays. It lives in `CFBundleDisplayName` and `Brand.swift`.

## Phase log

**A · 24 December.** Three independent review rounds on the drafts. 8 high and
13 medium findings fixed, reviewer verdict Ready. See [the log](ux/REVIEW.md).

**C · 24 December.** Taken before B so the app could be written against a
working relay. 13 server tests pass. The Docker image builds and answers.
`ios/check-peer.sh` runs the app's Swift pairing code against the real server:
wrong and reused codes, tampering, replay, garbage in the queue, an app restart,
a relay outage and unpairing. Stored files contain no readable content.
