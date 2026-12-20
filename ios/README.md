# Hey Mac - iOS Desk Assistant

Real-time facial expression animation system for iPhone Xs running as a miniature iMac G4 desk assistant.

## Target hardware

**iPhone Xs running iOS 18.7.7.** iPhone-only, landscape-only. Xcode deployment target is iOS 18.6.
(iPhone Xs, not iPhone X — the X cannot go past iOS 16.)

## Project Structure

```
ios/
├── HeyMac.xcodeproj
├── Info.plist                      # App configuration (GENERATE_INFOPLIST_FILE is NO)
├── HeyMac/
│   ├── Models/
│   │   ├── Expression.swift        # Data models
│   │   └── ExpressionManager.swift # State machine
│   ├── Services/
│   │   ├── ClaudeAPIClient.swift
│   │   ├── SpeechRecognizer.swift  # SFSpeechRecognizer + AVAudioEngine
│   │   └── SpeechSynthesizer.swift
│   ├── Config/
│   │   └── AppConfig.swift         # Model + Secrets.plist loader
│   ├── ViewModels/
│   │   └── AssistantViewModel.swift
│   ├── Views/
│   │   └── AnimationPlayer.swift   # Video player component
│   ├── ContentView.swift           # Main UI
│   └── HeyMacAppApp.swift          # App entry point
└── README.md
```

Animation assets are not stored here. `../animations/assets/videos/` and
`../animations/assets/animations_manifest.json` are pulled into the app bundle as folder
references, so regenerating them is picked up automatically on the next build.

## Features

- **Expression States**: Neutral, Smiley, Questioning
- **Smooth Transitions**: Morphing animations between expressions
- **Idle Loops**: Seamless looping animations for each state
- **State Machine**: Queue-based transition management
- **30fps Playback**: Smooth H.265 video playback

## Setup

### 1. Regenerate animations (optional)

```bash
cd ../animations
./.venv/bin/python generate_all_assets.py
```

See the root `README.md` for creating the venv. Output goes to `../animations/assets/` and is
bundled on the next build.

### 2. Open in Xcode

Open `HeyMac.xcodeproj`. Nothing else to configure — sources are a synchronized folder group and
the animation assets are already wired into Copy Bundle Resources.

### 3. Target configuration (already set)

- Deployment Target: iOS 18.6
- Device: iPhone Xs on iOS 18.7.7, landscape only, iPhone-only
- Bundle Identifier: `Veikko.HeyMac`

### 4. API keys

Put keys in `ios/.env` (gitignored). Do not enter them in the app UI.

```bash
cd ios
cp .env.example .env
# edit .env and set:
# ANTHROPIC_API_KEY=sk-ant-...   # required (Claude)
# OPENAI_API_KEY=sk-...          # recommended (natural TTS via gpt-4o-mini-tts)
# TAVILY_API_KEY=tvly-...        # optional (live web search via Claude tool use)
```

Without `OPENAI_API_KEY`, speech falls back to Apple's local `AVSpeechSynthesizer`
(often a robotic compact voice on the simulator).

Without `TAVILY_API_KEY`, general web search is unavailable. Recognized place requests use Apple Maps local search instead.

During an active session Claude receives up to four prior exchanges and the
latest product comparison with source excerpts. Cancel the chat, mute or
let the 45-second listening window expire to clear this in-memory context.
With Tavily enabled, product research can prepare a recommendation and
links to up to three listings. Say “Send me both”, “Send me the second one” or “Compare keyboards
and send me both”. With multiple options, repeat the full send command
after clarification. Identical payloads are suppressed for two minutes
within the running app. Acceptance does not guarantee receipt.

Pushover uses a separate device-only Keychain item. On a private physical
Debug launch, provide PUSHOVER_APP_TOKEN and PUSHOVER_USER_KEY as temporary
process environment variables from a private launcher. Remove them after
launch. Never save them in shared schemes. The build does not import these
values from .env. Release reads Keychain only. Simulator sends are disabled
except for synthetic receipts in offline UI tests.

The build (`./run.sh` or Xcode) runs `scripts/generate_secrets.sh`, which writes
`HeyMac/Config/Secrets.plist` into the app bundle. Claude model: **claude-haiku-4-5**.

Smoke-test Claude without launching the app:

```bash
cd ios
python3 scripts/smoke_test_claude.py
```

### 5. Build and Run

```bash
cd ios
./run.sh
```

Or open `HeyMac.xcodeproj` in Xcode. Real device recommended for performance testing.

## Architecture

### Expression Manager

The `ExpressionManager` class manages:
- Current expression state
- Transition queue (prevents interruption during transitions)
- Animation playback coordination
- Manifest loading and animation lookup

### Animation System

**Idle Loops** (2.5 seconds):
- Seamless looping animations
- Fully drawn expression that repeats

**Transitions** (0.5 seconds):
- Morphing animation between two states
- Uses interpolation of facial feature positions

**State Machine Logic**:
The smile and questioning face use a reversible 0.5-second SwiftUI transition
in `ExpressiveFace`. The eye centers stay at x = 197 and 395
in the 600-unit artwork as the brows and mouth change. Use frames 0000 and
0014 of `transition_smiley_to_questioning` for the two image sets. Reduce Motion switches directly to the
destination. The other manifest transitions use video playback.

1. User requests expression change
2. If transitioning, queue the request
3. Play transition animation
4. Switch to target state's idle loop
5. Process queued requests if any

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
123.6 × 59.2 mm. The layout reserves 9% on each side of the landscape screen
for the bezel, corners and alignment. Only the background extends to the edges.

### API Control (Future)

Add HTTP server to accept expression change requests from Home Assistant or other services.

## Technical Details

- **Resolution**: 2436×1126 (iPhone X landscape)
- **Frame Rate**: 30fps
- **Format**: H.265/MP4 (iOS optimized)
- **Animation Drawing**: Variable stroke width (tapered effect)
- **Background**: iMac G4 photo background

## Development Notes

### Adding New Expressions

1. Define state in `animations/face_states.py`
2. Add to `ALL_STATES` dictionary
3. Run `generate_all_assets.py`
4. Add case to `ExpressionState` enum in Swift
5. Update UI with new button

### Optimizing Performance

- Reduce resolution for smoother playback
- Lower frame rate to 24fps
- Use PNG sequences instead of H.265 if video decoding is slow
- Pre-load next transition animation

## Future Enhancements

- [x] Web search tool (Tavily + Claude tool use)
- [ ] HTTP API for remote control
- [ ] Home Assistant integration
- [ ] More expressions (thinking, confused, excited)
- [x] Speech-driven mouth movement
- [ ] Servo control for screen tilt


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
a repeating two-note chime and Cancel and Repeat buttons appear at expiry.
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
Sonnet 4.6 for this request only. Say the latter during an active conversation
to revisit the preceding question. The next ordinary request uses Haiku 4.5.

“Consult an advisor, compare these keyboards” keeps Haiku in charge.
The app offers one Sonnet consultation for explicit comparisons or
trade-offs after obtaining at least two distinct sources. “Consult an
advisor” alone can use the current shortlist. The advisor receives the
conversation and tool evidence. Both opt-in modes may cost more. Automatic
escalation is disabled. Local commands bypass model selection.
