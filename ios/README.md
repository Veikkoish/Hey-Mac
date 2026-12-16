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

Without `TAVILY_API_KEY`, Claude answers from training knowledge only (no `search_web` tool).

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
1. User requests expression change
2. If transitioning, queue the request
3. Play transition animation
4. Switch to target state's idle loop
5. Process queued requests if any

## Usage

### Face controls

Say “Hey Mac” or tap the face to start listening. Ask a question, then speak
follow-ups during the 45-second session without repeating the wake word.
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
- [ ] Mouth sync / voice-triggered expressions
- [ ] Servo control for screen tilt


## Offline UI regression tests

From the repository root, run `./ios/test.sh` or select HeyMac in Xcode and press ⌘U.
The script defaults to the same iPhone Xs on iOS 18.6 as run.sh. To change it, use
`DESTINATION='platform=iOS Simulator,id=<simulator UUID>' ./ios/test.sh`.
Use `./ios/test.sh -only-testing:HeyMacUITests/HeyMacUITests/testConversation` for one flow.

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
disconnection, partial replies and late search results using synthetic responses.
These tests use the real request and response parsers. The partial reply test
splits a buffered message into two chunks in Debug.

Before a release, check real microphone permissions, wake recognition, interruptions,
audio playback and a live search on the intended device. The simulator fixtures
cannot verify audio quality, provider availability or network latency.
