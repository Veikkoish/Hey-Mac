# Hey Mac app

One app with two roles, chosen in setup and changeable in Settings.

- **Desk**: landscape, voice first, built for an iPhone Xs (iOS 18.7) in the
  printed iMac G4, or any iPhone on a stand.
- **Companion**: portrait, typed chat, past chats and what the desk sends.

iPhone only, iOS 18.6 or later.

```
HeyMac/
  App/         Entry point, shared state, notifications, orientation
  Brain/       The boundary to whatever does the thinking
  Abilities/   Weather, calendar, reminders, lists, memory, Shortcuts
  Peer/        Pairing, encryption and the relay connection
  Config/      Name and links (Brand), settings, Keychain
  Models/      Chats, timers, search results, commands
  Services/    Claude, search, speech, places, timers
  ViewModels/  AssistantViewModel (desk), ChatSession (companion)
  Views/       Desk, Companion, Setup, Shared
```

To add another backend, such as a remote agent, implement `Brain` and return it
from `AppSettings.makeBrain()`. It gets text, history and a style, and streams
status, text, links, approval requests and a final reply. No view changes.
`ScriptedBrain` is a small example that uses all of them.

Abilities work the same for every brain and for plain commands without one. Add a
new one to `catalog` and `perform` in `Abilities.swift`, and its sentences to
`AbilityCommand`. Anything that changes or sends goes through `approve`.

## Setup

### 1. Open in Xcode

Open `HeyMac.xcodeproj`. The simulator needs nothing else. For a real iPhone, pick your own team and bundle
identifier under Signing & Capabilities.

### 2. Keys

Enter them in the app. They go to the Keychain. Nothing from `.env` is ever
built in, and `./check-release.sh` verifies that for a Release build.

To skip pasting keys into a simulator, copy `.env.example` to `.env` and run
`./run.sh desk --keys`. `HEYMAC_DEMO=brain ./run.sh companion` answers without
any key or network.

Without an OpenAI key, speech uses the iPhone's own voices. Without a Tavily
key there is no general web search, but places work through Apple Maps.

### 3. Pairing and notifications

Phones on the same Wi-Fi find each other with Bonjour and need no server. Nothing
wakes a closed companion that way, so items arrive when it is opened.

For use away from home and for notifications, run the [relay](../relay/README.md)
and enter its address on the desk under Settings → Away from home. Simulators can use
`http://localhost:8787`. The simulator can't scan, so use
Share code or `xcrun simctl openurl booted '<link>'`.

Push on a real iPhone needs a paid Apple Developer team. Enable Push
Notifications for the App ID, then build with
`PUSH_ENTITLEMENTS=Push.entitlements` in the target's build settings. It is off
for devices by default so that the app builds with a free team.

During an active session Claude receives up to four prior exchanges and the
latest product comparison with source excerpts. Cancel the chat, mute or
let the 45-second listening window expire to clear this in-memory context.
With Tavily enabled, product research can prepare a recommendation and
links to up to three listings. Say “Send me both”, “Send me the second one” or “Compare keyboards
and send me both”. With multiple options, repeat the full send command
after clarification. Identical payloads are suppressed for two minutes
within the running app. Acceptance does not guarantee receipt.

Pushover remains for developers only: a Debug build on a real device sends
there when launched with PUSHOVER_APP_TOKEN and PUSHOVER_USER_KEY in its
environment. Release builds don't contain it.

`python3 scripts/smoke_test_claude.py` makes one small paid request with the key
in `.env`, without the app.

### 4. Build and run

```bash
./run.sh
```

```bash
./run.sh companion
```

Or open `HeyMac.xcodeproj` in Xcode. Real device recommended for performance testing.

## The face

`FacePose` in `Views/Desk/ExpressiveFace.swift` holds each expression as brow, eye and mouth
positions in a 600-unit square. Poses blend into each other from wherever the
face is, so a change can reverse halfway. The smile and the thinking face use
the original artwork at rest. Reduce Motion switches directly.

To add an expression, add a pose and a case to `FaceExpression`, then show it from
`AssistantViewModel`. [CHARACTER.md](../docs/CHARACTER.md) says when each one fits. The
videos in `../animations` are the original drafts and aren't part of the app.

## Usage

### Face controls

Say “Hey Mac” or tap the face to start listening. Ask a question, then speak
follow-ups during the 45-second session without repeating the wake word.
While listening, tap anywhere to cancel the chat and return to standby.
Taps within 0.3 seconds of the previous accepted tap are ignored. Say “idle,”
“back to idle,” “go back to idle,” “go back to idling,” or “go rest” on its own
for the same result. A brief “Chat canceled” message confirms the action.
Hold anywhere on the screen for two seconds to mute, including over a reply.
Headphones appear and the conversation closes. Tap **Muted · Tap to unmute**
to return to standby. Tapping the face while muted keeps the microphone off.

The front shell opening in `hardware/Exports/Disp-front.stl` measures about
123.6 × 59.2 mm. The printed iMac layout reserves 9% on each side of the
landscape screen for the bezel, corners and alignment. Only the background extends
to the edges. The stand layout uses the whole screen.

Tap beside the face for Mute and Settings, or say “mute” or “open settings”. On a
stand both are always visible. Tap a countdown to cancel its timer.

## Tests

None of these use keys, live services or a microphone.

| | |
|---|---|
| `./check-models.sh` | Commands, timers, streaming, errors, stored chats |
| `./check-peer.sh` | The pairing code, phone to phone and against a real local relay |
| `./test.sh` | UI on an iPhone Xs simulator |
| `DESTINATION='platform=iOS Simulator,name=<an iPhone 17 simulator>' TEST_VIDEO=off ./test.sh -only-testing:HeyMacUITests/CompanionTests` | UI of the everyday iPhone |
| `./test-pair.sh` | Two simulators, no server: pair, send, away for a while, unpair |
| `MODE=relay ./test-pair.sh` | The same through a local relay, with a mock push and an outage |
| `./store-screenshots.sh` | Takes the App Store pictures in a simulator it creates and deletes |
| `./check-release.sh` | A Release build has no keys or test code |

## Offline UI regression tests

From the repository root, run `./ios/test.sh` or select HeyMac in Xcode and press ⌘U.
The script defaults to the same iPhone Xs on iOS 18.6 as run.sh. To change it, use
`DESTINATION='platform=iOS Simulator,id=<simulator UUID>' ./ios/test.sh`.
Use `./ios/test.sh -only-testing:HeyMacUITests/HeyMacUITests/testConversation` for one flow.

To review speech offline, run `SIMCTL_CHILD_HEYMAC_UI_TEST=meter ./ios/run.sh`.
After two seconds of simulated loading, three audible tones alternate with
silence. The mouth should move only during the tones and settle between them.
Use `fallback` in place of `meter` to simulate a failed download and hear
the system voice. Local movement approximates words from speech callbacks.
Reduce Motion keeps the mouth still in normal use.

For a manual offline walkthrough, run `SIMCTL_CHILD_HEYMAC_UI_TEST=flow ./ios/run.sh`
from the repository root. The script keeps this setting out of simulator boot.
If every test opens the same scenario after a manual boot, restart the simulator
without the override before running the suite.

The Debug test runner sets HEYMAC_UI_TEST at launch. It substitutes utterances,
search events, replies and permission outcomes, so tests require no keys, network or
microphone. The Next button appears only in scripted test flows. Tests exercise SwiftUI,
wake parsing, session transitions, reply cleanup, scrolling and face gestures.
They check element bounds and overlap, compare idle face captures with motion enabled
and disabled, and keep screenshots under Xcode's Report navigator for visual review.
The suite checks element frames and compares the outer band of screenshots with
a background-only launch. On the Xs it reserves 18 points inside the estimated
physical opening on every side. The pixel check ignores the transient iOS home
indicator. It assumes the phone is centered in the shell.

Run `./ios/test.sh -only-testing:HeyMacUITests/ServiceFlowTests` to exercise
disconnection and retry, empty and partial replies, and cancellation during search.
The delayed search fixture waits for release even after mute. The test checks that
the client cancels before sending the result back to Claude. The local and cloud
speech scenarios inject transcripts during simulated playback. They exercise
the interruption policy without starting the audio engine or contacting OpenAI.
These tests use the real request and response parsers. The partial reply test
splits a buffered message into two chunks in Debug.

Before a release, check real microphone permissions, wake recognition, interruptions,
audio playback and a live search on the intended device. The simulator fixtures
cannot verify audio quality, provider availability or network latency.

### Places

Try “Look up restaurants in Helsinki”. A named area takes precedence.
Say “Set my desk location to Kallio, Helsinki” to save an area on this
device or “Forget my desk location” to clear it. “Near me” uses the
saved area first. Otherwise, Hey Mac requests permission for a single
location fix and uses the neighborhood or town. If it cannot get one,
reply with a town. “Actually, in Turku” changes the search, not the saved
area. No continuous location tracking. Provider requests can contain the
area name. Without Tavily, Apple Maps search supplies place names,
addresses and Apple Maps directions. This still requires connectivity.

With Tavily, ask “Find hardware stores near Kallio in Helsinki”, then
“Send directions to the second one”. Branch and address must be quoted
from one page. Reported hours may change. Without comparable source
distances, use the name or ordinal. Google Maps chooses the origin on
the receiving phone. No Google API key or location access required.
Use ./check-models.sh for local URL, evidence and selection checks.

### Local timers

Try “Set a pasta timer for nine minutes”, “Start a two-minute tea timer”,
“List my timers”, “How long is left on pasta?”, “Add two minutes to pasta”
and “Cancel the tea timer”. Repeat the full command with a different name
if a timer already exists. Up to 20 names and seven days per duration.
The countdown shows the next three timers and a count of the rest.
Mute and chat cancellation leave timers running. While the app is active,
a repeating two-note chime and Stop and Repeat buttons appear at expiry.
Say “dismiss”, “cancel”, “OK”, “thanks” or “repeat” without a wake word.
Repeat uses the full duration including extensions. When muted, use the
buttons. Allow notifications for background alerts. If denied, foreground
alarms still work. iOS controls background sound and presentation.

No Claude key is needed. Timer names, durations and deadlines persist
locally. Timer commands bypass Claude and web search. The normal voice
receives the confirmation text, including the timer name, when configured.
Offline speech uses the local voice. A cloud voice service error while
online leaves the countdown visible. The microphone pauses through timer
speech on either path. Offline voice input requires on-device recognition.

### Test video

`./ios/test.sh` records the selected simulator and writes a silent
`ios/TestRun.mp4` using Python 3 and FFmpeg with drawtext and libx264.
Use a dedicated simulator for the run. Temporary raw video is local and
removed after rendering. Each launch contributes only the interval from
the face appearing to test teardown or the next launch. The synthetic
bezel test has no screen, so the video diagrams its input points.
Labels identify the test and fixture. Short results hold for readability.
Use `TEST_VIDEO=off ./ios/test.sh` for XCTest alone, or set TEST_VIDEO to
an absolute MP4 path to keep multiple runs. See the XCTest log for pass
and fail results. `./ios/check-models.sh` is separate and has no screen.

### One-request model choice

“Think harder, compare these keyboards” and “Get a second opinion” use
Sonnet 5.6 for this request only. Say the latter during an active conversation
to revisit the preceding question. The next ordinary request uses Haiku 5.5.

“Consult an advisor, compare these keyboards” keeps Haiku in charge.
The app offers one Sonnet consultation for explicit comparisons or
trade-offs after obtaining at least two distinct sources. “Consult an
advisor” alone can use the current shortlist. The advisor receives the
conversation and tool evidence. Both opt-in modes may cost more. Automatic
escalation is disabled. Local commands bypass model selection.
