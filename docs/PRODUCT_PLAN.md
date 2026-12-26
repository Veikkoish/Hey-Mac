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
8. **Models are Haiku 5.5, and Sonnet 5.6 for harder requests.** Sonnet 5.6
   rejects a forced tool choice, so Haiku always starts a place search. Tested
   with scripted answers only, never against the live API.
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

### Direct pairing

Default since 24 December. The code has no address in it. The desk announces a name with
Bonjour (`_heymac._tcp`), derived from the pairing key and the date. The companion
connects to that name. TLS with a pre-shared key makes both prove they hold the
key before any data flows: the code's key while pairing, a key that also depends on
the X25519 exchange afterwards. Messages keep the encryption below inside it.
Each message is confirmed after it is stored, and shown once even if the confirmation is
lost. A goodbye the other phone missed is delivered when they next meet. A pairing
uses one path: setting or removing a relay means pairing again. TLS-PSK here has no forward
secrecy, the same limit as below.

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

**B, D and E · 24 December.** The brain, the desk and the companion landed in
one commit. The brain replaced code that both roles needed at the same time, so
splitting it would have left a commit that didn't build. The desk regression
suite (42 tests) passes on the iPhone Xs simulator, 8 new desk flow tests pass
there too, and 8 companion tests pass on iPhone 17. `check-release.sh` confirms
that a Release build has no keys and no test code. Fixed during review: typing a
key on the desk lost focus when the keyboard opened, and a late task could have
turned the microphone back on while settings were open.

**F · 24 December.** `ios/test-pair.sh` runs a relay on this Mac and drives the
desk on iPhone Xs and the companion on iPhone 17 at the same time: pairing,
sharing the key, links, timers, a mock push that opens the right tab, a relay
outage with a queued item, and unpairing. It found a crash on every notification
tap and a setup screen that stayed open after pairing by link. Both are fixed.

**G · 24 December.** The reviewer went through real screenshots of both roles.
Findings and fixes are in [the log](ux/REVIEW.md). The largest change came from
one of them: a Claude key shared with the desk now lasts only as long as the
pairing. The two-phone test checks that it is gone. New tests cover denied
microphone access, the largest text size on the desk and an expired code.

**H · 24 December.** Privacy policy draft,
READMEs and device checks. Final code: 53 desk tests, 8 companion tests, the
two-phone run over localhost and Wi-Fi address, 13 relay tests, the offline
model and pairing checks, and the Release scan all pass.
