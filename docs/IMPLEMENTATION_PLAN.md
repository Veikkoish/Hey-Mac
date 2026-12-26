# Hey Mac – Implementation Plan & Tech Stack

## Start here for a new session

Read the [project overview](../README.md), [iOS guide](../ios/README.md) and this
plan. Check the working tree and relevant code before starting the next feature
phase. Work through the phases below, fix issues as you go and
update this plan with verified results, remaining risks and the next step.

Hey Mac is a miniature 3D-printed iMac G4 running a native SwiftUI assistant on
a landscape iPhone Xs with iOS 18.7.7. The physical opening in
`hardware/Exports/Disp-front.stl` crops the display. Keep foreground content at
least 18 points inside the estimated cutout on all sides. Preserve the existing
face artwork, G4 background and minimal interface. Keep model names, microphone
icons, wake prompts and debug labels off the normal screen.

**Current work:** the [two-role app plan](PRODUCT_PLAN.md) from 24 December 2026.
The roadmap below describes the single-purpose prototype it builds on.

## Feature roadmap · 17 December 2026

**See phase reviews below. Verify Phase 1 speaker timing on the mounted Xs.**
Phases 1 and 2 were committed together in `56e1491`.
The reliability record below is background for regression checks.

Get a useful answer at the desk and take the result along on the phone.
See the review notes below for implementation status. The order after Phase 1 is flexible.
Named timers can ship independently of the research and delivery work.

### Phase 1 · Make the mouth move with speech

Implementation lives in `SpeechSynthesizer.swift`,
`ContentView.swift` and `ExpressiveFace` in `Views/AnimationPlayer.swift`.

- Drive a small, smoothed mouth opening from actual playback. The app enters
  speaking state while cloud audio is still downloading. Keep the mouth closed
  until sound starts. Use [AVAudioPlayer metering](https://developer.apple.com/documentation/avfaudio/avaudioplayer)
  for cloud playback and [speech delegate word timing](https://developer.apple.com/documentation/avfaudio/avspeechsynthesizerdelegate)
  for approximate local motion, including fallback. Avoid microphone input.
- Animate only the mouth. Preserve the existing smile at rest, fixed eye
  spacing, brows, blink and glance. Stop updates during silence and at rest.
  Respect Reduce Motion. Keep the renderer independent of provider names.
- Finish when both voices animate during playback, pauses settle naturally,
  and mute, interruption, cancellation, failure or completion immediately
  restore the resting mouth. Late callbacks must not animate the next reply.
  Check synthetic playback separately from real speaker output.

Later polish can distinguish listening, thinking and searching through gaze
and brows. Keep it separate from the first mouth implementation.

### Phase 2 · Remember options and research products

“Compare two quiet mechanical keyboards under €150 available in Finland.”
→ “Which has the better battery?” → “Send me both.”

- Reuse Tavily and the Claude tool loop. Keep bounded session history
  in memory. Clear it on cancellation, mute or expiry.
- Keep structured results with stable IDs, exact variants, titles, direct
  product URLs, supporting sources and time checked. Resolve “the second one”
  in spoken order. Clarify ambiguous selections.
- Compare the user's criteria, including local availability, price, shipping
  and compatibility where relevant. Distinguish manufacturer specifications
  from independent reviews. Flag stale prices, conflicting evidence and
  unknown costs. Never invent prices, URLs or availability.
- Speak the bottom line and the decisive trade-off. Prepare a phone summary
  with a recommendation and clickable links for every shortlisted item.
  Reuse verified results for follow-ups. A new session must start empty.

### Phase 3 · Deliver the bottom line and links through Pushover

**Live delivery verified on 17 December 2026.** A direct [Pushover](https://pushover.net/api)
API test using the credentials in the gitignored `ios/.env` returned HTTP 200
and status 1. Veikko confirmed receipt on his phone. No repeat setup test is
needed. In-app sends require separate Keychain provisioning. Use one personal destination,
store credentials in Keychain for the app and keep them out of prompts and logs.

- On “send me that” or an upfront request to send results, resolve the
  selection locally. Ask if ambiguous. Search content cannot authorize a send.
- **Every research notification must include a bottom line and clickable
  links.** Lead with the pick and why. Put each option's name and verified
  HTTPS link on its own line. Use Pushover's supplementary URL and URL title
  for the main action. Keep links out of spoken replies.
- For a comparison, include the key trade-off and a direct link per option.
  For a destination, include the branch, address and Google Maps directions.
  If a link is missing, find a reliable source or explain the gap before sending.
- Send only the requested results, never a transcript. Prevent duplicate
  sends. Distinguish API acceptance from delivery. Verify links open the
  intended variants or destinations on the receiving phone.

### Phase 4 · Research places with Google Maps

“Find a hardware store still open near Kallio.” → “Send directions to the closest one.”

- Research [Google Places](https://developers.google.com/maps/documentation/places/web-service/usage-and-billing)
  for matching branches, opening hours and place IDs. Compare coverage in
  Finland, cost, credentials, attribution and storage rules with
  [MapKit local search](https://developer.apple.com/documentation/mapkit/mklocalsearch/request).
  Check whether route duration requires a separate routing service. Keep
  straight-line distance distinct from travel time.
- Use a spoken area or configured desk area first. Ask for location only
  when needed. Confirm ambiguous branches and flag unverified opening hours.
- Start with a [Google Maps URL](https://developers.google.com/maps/documentation/urls/get-started)
  for a known destination. This needs no Google API key and can ship with
  Phase 3. Include a place ID when available. Leave the origin to the receiving
  phone. Verify the link opens the exact branch before adding paid lookup.

### Phase 5 · Run named timers locally

“Set a pasta timer for nine minutes.” → “Add two minutes to pasta.”
→ “How long is left on pasta?” → “Cancel the pasta timer.”

- Support multiple concurrent timers, listing, remaining time, extension
  and cancellation by name. Clarify duplicate names. Keep operation local
  and independent of Claude, connectivity and the chat session.
- Persist deadlines across relaunches. Schedule local alerts and handle
  denied notification permission honestly. Canceling a chat or muting the
  microphone must leave timers running. Stop only the requested timer.
- Verify two overlapping timers, an extension, a relaunch and a single alert
  per expiry. Keep timer feedback inside the bezel.

### Phase 6 · Let Haiku consult Sonnet on harder requests

Keep Haiku as the everyday default. Add per-request model selection in
`AppConfig.swift` and `ClaudeAPIClient.swift`. Keep model names off the face.

- **Explicit choice.** “Think harder” or “get a second opinion” routes that
  request to Sonnet with the relevant question, constraints and evidence.
  Return to Haiku afterward. Start here for predictable behavior and cost.
- **Optional advisor.** Evaluate Anthropic's beta
  [advisor tool](https://platform.claude.com/docs/en/agents-and-tools/tool-use/advisor-tool)
  with Haiku as executor and Sonnet as advisor. Let Haiku gather facts first.
  Offer one consultation per user request for difficult trade-offs or
  conflicting sources. Preserve the budget across tool rounds. Recheck
  model compatibility and beta requirements at implementation time.
- The advisor sees the supplied conversation. Limit context, exclude
  credentials and keep all sending decisions in app code. No advisor calls
  for timers, ordinary chat or simple lookups. If advice fails, disclose it
  and offer the best supported answer without repeating external actions.
- Compare Haiku alone, direct Sonnet and assisted Haiku on the same research
  questions. Assess recommendation quality, source accuracy, latency and
  cost before enabling automatic escalation. Keep one concise spoken answer
  and the same linked phone summary in every mode.

### Phase 7 · Make Hey Mac aware of its capabilities

**Implemented and reviewed on the Xs simulator. Mounted checks remain open.**

First observation · 17 December 2026. Asked “What are you able to do?”,
Hey Mac described its reply style, omitted local timers and broadly denied
being able to send things or look things up. The screenshot does not establish
which services were configured.

- Give a short, natural overview of useful tasks with an example the user
  can try immediately. Answer specific follow-ups like “Can you send links
  to my phone?” with the supported scope and how to ask.
- Review the system prompt and local routing together. Base answers on
  what the app can do, including actions handled outside the model. Account
  for named timers, research, comparisons, Maps directions, sending selected
  results to the paired phone and optional second opinions.
- Distinguish built-in features, missing setup and temporary failures.
  Keep credentials out of prompts. Explaining an action must never trigger
  it or imply it succeeded.
- Verify the original question and follow-ups with search and phone delivery
  independently enabled and disabled. Mock all sends. Check that the answer
  stays concise, names a working feature and makes no unsupported promises.

#### Location awareness

Second observation · 17 December 2026. Hey Mac said it had “no GPS”
and stopped instead of asking where to search.

- Use an explicitly spoken area first. For “near me”, prefer a saved desk
  area if configured. Otherwise offer a one-time location lookup using
  iOS Core Location with When In Use permission. Avoid background tracking.
- Use only the area needed for the search. Keep precise coordinates out
  of model prompts and distinguish the desk’s location from the receiving
  phone’s starting point for directions.
- If permission is denied or the location is unavailable or stale, ask
  “Which town or neighborhood should I search?” Continue with the spoken
  answer. Explain any separate search limitation accurately.
- Test “Find a hardware store near me” with a saved area, approximate
  location, denied permission and no fix. Verify “Actually, in Kallio”
  overrides the default without changing the saved area.

#### Web search with a named location

Third observation · 17 December 2026. “Look up restaurants in Helsinki”
returned “Can't browse the web right now” and a request for cuisine or
neighborhood, with no results. Helsinki is enough to start a search.
This case needs neither GPS nor a saved desk area.

- Check whether the installed build loaded the Tavily configuration,
  offered the search tool, invoked it and received usable results. Distinguish
  missing configuration, skipped tool use, service failure and empty results.
  Keep credentials out of diagnostics.
- With search available, return a short, source-backed shortlist. Offer
  to narrow it by cuisine or neighborhood afterward. If search is unavailable,
  explain the specific limitation without implying more preferences will fix it.
- Replay the exact request with mocked results, missing configuration,
  a failed request and an empty response. Verify that denying location
  permission does not block a named-city search.

#### Keep stage directions out of replies

Fourth observation · 17 December 2026. Hey Mac displayed and read aloud
`*whirrs and tilts screen*` before a ten-minute pasta timer reply.

- Instruct the model to omit stage directions, sound effects and narrated
  gestures. Filter any that slip through before displaying even partial
  replies or passing text to either speech engine.
- Replay the example with the direction split across response chunks.
  Verify that only the actual answer appears and is spoken, without a
  leading blank line. Preserve legitimate emphasis and ordinary first lines.
- Check separately that the local timer actually started before confirming
  it. The screenshot alone cannot establish whether it was scheduled.

#### Visible timer countdown and speech echo

Fifth observation · 17 December 2026. After the pasta timer confirmation,
there was no visible countdown to tell whether the timer had started.
The robotic local voice also triggered a false follow-up when Hey Mac
heard its own timer reply.

- Reproduce the ten-minute pasta request. Check that the local timer
  was created, the deadline persisted and the alert was scheduled or its
  absence disclosed. Confirm success only from the actual timer state.
- Show the timer name and a live countdown such as `Pasta  09:59` inside
  the 18-point bezel clearance. Keep it visible when the chat closes and
  while muted. Derive remaining time from the saved deadline. Check
  overlapping timers, extension, cancellation, expiry and relaunch.
- Use the same voice as ordinary replies for all timer confirmations,
  remaining-time queries and other timer responses. Fall back to local
  TTS only when offline. Keep timer operations local so voice availability
  never delays starting, extending or canceling a timer.
- Verify voice consistency online, local fallback offline and a return
  to the usual voice after reconnecting. Prevent echo on both voice paths
  and resume listening promptly for genuine follow-ups.
- Test with simulated echo and on the mounted Xs at normal and high
  speaker volume. Stay silent during and after the reply. Expect no new
  transcript, model request or timer change. Then ask “How long is left
  on pasta?” and verify the answer agrees with the countdown.

#### Alarm interaction and video review

- Chime on expiry. Offer Cancel and Repeat on screen. Accept dismiss,
  cancel, OK, thanks and repeat without a wake phrase while ringing.
  Repeat the full interval and leave other timers intact. Respect mic mute.
- Produce a labeled MP4 of the actual simulator cases without app launch,
  setup and teardown. Review the rendered result as well as assertions.

### Later ideas

Conversions, reminders, a read-only calendar briefing and a single approved
Home Assistant scene are candidates. Revisit after using the features above.
Defer general outbound messaging, uploads and persistent personal memory until
there is a specific use case.

## Working efficiently

- Do small, closely related or context-heavy tasks directly. Estimate the total
  tokens for briefing, duplicated investigation, coordination and review before
  delegating. If doing the work directly is cheaper, do it directly.
- Use non-frontier models for subagents. Delegate only clearly bounded tasks
  where this saves tokens. If no suitable non-frontier model is available,
  work directly. Run independent tasks in parallel when useful.
- Give each subagent a specific outcome, relevant files, ownership boundaries,
  constraints and a verification step. Share only necessary context. Ask for
  a short report of changes, evidence and unresolved issues. Avoid overlapping
  edits. The main agent integrates the work and verifies the combined result.

## Milestone review and fixes

For routine edits, check that the app builds. Reserve full end-to-end runs
for major milestone reviews or explicit requests. Avoid repeating the suite
after each small change.

**Keep Pushover offline during all automated tests and routine checks.**
Use a mock sender and synthetic responses, even when live credentials are
available. Only send a live test notification when Veikko explicitly requests
one. Send it once, without automatic retries.

After each major milestone, review the complete change and its interactions with
the rest of the app before marking it complete or committing it.

1. **Review the experience.** Launch with `./ios/run.sh` from the repository root.
   Inspect actual simulator screenshots and transitions. Check usability,
   accessibility, Reduce Motion, gesture conflicts, readability and bezel clearance.
2. **Review the implementation.** Check correctness, regressions, race conditions,
   recovery, test coverage, maintainability and unnecessary complexity. Review
   scalability, latency, memory, battery use, network costs, security and privacy,
   including credentials, microphone state, logs and data sent to providers.
3. **Prioritize findings.** Record the impact, reproduction or evidence, and
   proposed fix. High includes crashes, privacy breaches and broken core flows.
   Medium includes recurring usability problems, reliability gaps and material
   maintenance or performance risks. Low covers minor polish.
4. **Fix every high- and medium-priority finding.** Add regression tests where
   practical. Check builds during iteration. At the milestone review, run
   `./ios/test.sh` and check Release. Recheck affected areas as needed.
   If a fix is blocked, keep the milestone open and document the blocker.
   Track deferred low-priority issues in the plan.
5. **Record the outcome.** Summarize findings, fixes, checks run and anything
   still requiring the [mounted device](MOUNTED_DEVICE_CHECKS.md). Distinguish
   simulator results from physical-device observations.

## Commit policy

After reviewing and testing each phase, commit it locally before starting
the next phase. Do this without waiting for a reminder from Veikko. Give
each phase its own commit covering implementation, tests, documentation
and polish. Leave intermediate edits and feedback rounds uncommitted
unless Veikko explicitly requests an earlier commit.

Keep commit messages short, all lowercase and focused on what was implemented.
Use Veikko Kurki’s configured Git identity as the sole author and committer.
Do not add assistant or agent credits, co-author trailers or contributor entries.
Keep unrelated changes and credentials out of commits. Never expose API keys.
Push only when Veikko explicitly requests it.

## Current build

The landscape iPhone app handles Claude replies, optional Tavily search and local or
cloud speech. Say “Hey Mac” or tap the face to open a 45-second follow-up window.
Hold anywhere for two seconds to mute. Headphones and a tap-to-unmute button
appear while muted. While listening, tap again or say a standalone cancellation
command to return to standby. The layout targets the estimated shell opening.
The idle smile blinks, glances and floats in standby. After wake, the questioning
face stays up while listening for a transcript, processing or searching. The
face smiles when the answer is ready and throughout speech, regardless of
legacy expression tags. Follow-up listening restores the questioning face.
Reduce Motion keeps each pose still.
The shared HeyMac scheme includes offline frame and screenshot checks against
the estimated bezel opening. See [the test guide](../ios/README.md#offline-ui-regression-tests).

Offline service tests cover disconnection and retry, empty and partial replies,
cancellation during search, local interruption and cloud input suppression.
Fixtures use synthetic HTTP payloads and simulated transcripts. Production HTTP
replies are buffered. Only the Debug fixture splits a message into chunks.

## Verification and remaining risks

### Phase 2 review · 17 December 2026

The active session keeps the last four completed exchanges (600 characters
per question, 1,200 per answer) and the most recent comparison in memory.
Follow-ups include that context in the Claude request. Mute, cancel and
expiry share the reset path. The current question alone starts the next
session. No transcript is stored on disk by this feature.

Tavily results are numbered within each request. The terminal
`compare_products` tool selects up to three distinct HTTPS listings and
up to three supporting pages each. The app builds speech and the unsent
phone summary from the same ordered options. A listing URL is its ID.
The time checked records retrieval, not the age of a retailer's price.
The tool loop permits up to six searches in five model rounds.

Debug and Release built for Xs, iOS 18.6. Inspected the offline standby
screenshot. All 28 simulator tests passed, including reversed listing order,
summary links, follow-up context, simulated expiry and rejection of an unknown
page number. Separate Swift checks covered history bounds, source numbering,
duplicate pages and invalid links. No live requests or notifications.

**Remaining verification.** Tavily was unconfigured in the local build.
With search configured, try the Finnish keyboard example above, a battery
follow-up, an ambiguous selection and a new session. Check retailer links
against exact variants, shipping and stock. Search provenance alone cannot
confirm a listing matches the claim. The model still interprets references
and decides when evidence needs refreshing. Verify spoken length and the
45-second reset on device. Keep Pushover offline. Delivery and local
selection for sends belong to Phase 3.

### Phase 1 review · 17 December 2026

The baseline Debug build passed with the tap and voice cancellation edits.
On iPhone Xs simulator, iOS 18.6, the Debug `meter` scenario played synthetic
PCM through the same AVAudioPlayer path as downloaded audio. Captured frames
showed a still smile during loading, three openings, recovery between tones
and a return to the original smile after playback. The `fallback` scenario
forced a download failure and showed word-timed movement with AVSpeech.
The renderer observes only the mouth level and leaves the eye geometry intact.
Reduce Motion suppresses the opening. Mute, barge-in, audio interruption,
failure and completion share the playback cleanup path.

All 26 tests passed in one run of `./ios/test.sh`, including the new metered
mouth and bezel check, eye spacing, idle Reduce Motion, cancellation,
mute and simulated interruption. The standby timeout and runner restarts
did not recur. After extending the opening to the static questioning pose,
both Debug and Release built successfully. That pose was build-checked only.

No live provider requests or notifications were used. Check real MP3 levels,
speaker timing, long pauses, interruption recovery and fit on the mounted Xs
before tuning the meter threshold or local word durations.

### Conversation reliability · implemented, device checks outstanding

- **High, wake privacy.** A partial “Hey Mac” revised to “Hey Mackenzie” could
  authorize a turn. An inline wake could include earlier room speech in the
  request. Only completed wake phrases open standby sessions, and the command
  starts after the wake match. Both cases are in the wake tests.
- **High, mute and privacy.** The previous UI discarded late results while the
  tool loop could still send them to Claude. Muting invalidates the turn
  and cancels the producer. Listening cancellation applies before submission. A delayed synthetic search must unwind
  before the next request. Cancellation cannot recall data already sent.
  Provider HTTP bodies no longer appear in errors, logs or tool failures.
- **High, recognition and playback.** Late callbacks and queued restarts could
  affect a later turn. Capture generations, cancellable silence detection and
  playback identity checks isolate turns. No-speech termination schedules a
  restart. Single-word questions can finish after silence. Local playback
  ignores matching word sequences and yields to distinct speech after the
  grace period. Cloud playback keeps recognition paused.
- **Medium, recovery.** Empty replies could start silent playback and network
  errors could persist through retry. Empty replies return to listening with
  an error and a new request clears the prior failure.
- **Medium, simulator isolation.** A manual `flow` launch passed its environment
  to simulator boot and overrode subsequent XCTest scenarios. Confirmed with
  `simctl getenv`, restarted the simulator and excluded the setting from boot.
- **Review.** Launched offline via `./ios/run.sh` and inspected Xs screenshots
  of standby, listening, processing, search, speaking, muted and denied states.
  Face, text and controls stayed inside the estimated opening. Release built
  for iOS Simulator without Swift warnings. After restarting the simulator,
  `./ios/test.sh` passed all 20 tests on iOS 18.6, including Reduce Motion,
  gestures, large text and bezel checks. Verified boot and launch environment
  separation with stub commands. Real audio and provider calls were excluded.
- **Next.** No physical Xs was available to Xcode. Run the mounted checks,
  including idle recovery, actual 45-second expiry, rapid unmute, local and
  cloud playback, speaker echo, fit and power. Matching words can suppress a
  genuine repeated phrase and inaccurate recognition can bypass echo filtering.
  Verify with real audio before tuning. No sanitized provider recordings were
  found. Compare fixtures when recordings become available.

**Listening cancellation.** Tap anywhere
while listening or say “idle”, “back to idle”, “go back to idle”, “go back to
idling” or “go rest” on its own. Match locally before sending a request. A
question containing those words should still reach the assistant. Ignore taps
within 300 ms of an accepted tap. Show “Chat canceled” in the upper left for
two seconds and dismiss it on wake or mute.

**Eye spacing follow-up, 17 December 2026.** The bundled questioning face
was wider than the final animation frame. Replaced its PNG with frame 0014
from the same transition whose frame 0000 supplies the smile. Both eye centers
stay fixed as the brows and mouth move over 0.5 seconds. Reduce Motion selects
the end image directly. A simulator recording revealed a double image when
the panel closed. Keeping one canvas and pausing its timeline for static poses
fixed it. The regression test compares both outer eye edges and their separation
at the normal, halfway and questioning poses. Further expression polish remains open.

The corrected PNG and fixed-spacing transition passed the simulator eye
measurement and Release build. The last full run before cancellation edits
had an intermittent standby timeout in the idle-motion test and two runner
restarts. Earlier mute timeouts did not repeat. See the Phase 1 review for the subsequent run.

## Architecture notes

- The app currently calls Claude and optional Tavily search directly. Keep the
  native SwiftUI, Speech, AVFoundation and URLSession stack where practical.
- Local development uses `ios/.env` to generate a bundled secrets file. Keep
  builds containing personal keys private. Review credential handling before distribution.
- Extend the existing expression system and animation generators where useful.
  Introduce a backend only when a feature or security requirement warrants one.

### Phase 3 review

Only explicit local command patterns select a notification. Upfront sends
require a structured result on that turn. A single option uses its own
decisive detail to avoid including an unrequested alternative. Comparisons
include all requested links and prefer a uniquely named pick as the main link.
Oversize notes fail closed. No transcript or model tool can initiate delivery.
Review found that a plaintext duplicate cache could outlive the session.
It now stores only SHA-256 digests with a two-minute suppression window.
An in-flight post may already have reached the service when muted.
Late responses cannot reopen the session. No automatic application retries.
See ios/README.md for one-time device provisioning.

Xs simulator 18.6 Debug and Release passed, 29 UI tests passed, including
mocked acceptance, clarification and duplicate suppression. Inspected the
delivery screenshot. Rebuilt and repeated the affected flow after hashing.
Unsigned device Debug compiled before that change. Standalone selection
checks passed with ./ios/check-models.sh. No physical or live send test.

### Phase 4 review

Use the existing Tavily search and [Maps directions URLs](https://developers.google.com/maps/documentation/urls/get-started).
No new service, location permission, stored desk location or billing setup.
The model is instructed to ask for a missing area. Branch name and numbered
address must occur on the same search page. Unquoted hours are discarded.
Links include a labeled place ID when evidenced and omit origin. Multiple
branches need explicit selection. “Closest” requires comparable quoted
distances in m or km from the same reference with a unique minimum.
These are reported distances, never ETAs. No geocoding or live opening
status. Short search excerpts may miss a valid address. Review changed
unverifiable branch output to a clarification instead of an API error.

[Google Text Search](https://developers.google.com/maps/documentation/places/web-service/text-search)
offers place IDs, structured addresses and Enterprise-tier opening hours.
Optional routing summaries can return duration with routing parameters at
a higher tier. A directions URL alone provides no duration to Hey Mac.
[Billing and a key](https://developers.google.com/maps/documentation/places/web-service/usage-and-billing)
and [attribution and storage rules](https://developers.google.com/maps/documentation/places/web-service/policies)
apply, including Google Maps branding and limited caching with an exception
for IDs. [MapKit local search](https://developer.apple.com/documentation/mapkit/mklocalsearch/request)
can use an area and natural language without a separate Google key. It
doesn't supply Google IDs. Avoid transferring Apple search data into Google
links. Compare actual Finnish branch coverage and holiday hours on the
same Kallio query before adopting either provider. No live comparison yet.

Xs simulator Debug and Release passed, 30 tests passed. Rebuilt and
repeated the branch flow after adding comparable distances. Inspected
the screenshot for branch, unverified hours and mock acceptance. Offline
model checks covered encoding, IDs, origin, distance and missing evidence.

### Phase 5 review

Commands run before provider dispatch and use local speech. Moved the
missing-key message to cloud requests so wake and tap work without keys.
Timer state is separate from session memory. UserDefaults stores only
names and deadlines for this feature. Expired entries are pruned on the
next timer operation. iOS owns the one-shot alerts across relaunch.
Same-name extension replaces the pending request. Scheduling failure
removes stale alerts and warns the user. Foreground presentation uses
the system banner and sound. No polling, background task or new face UI.

Review caught stale spoken time after a lengthy permission dialog and
timer keyword matching product research. Recompute the reply after
scheduling and narrow command matching. Deterministic checks with a
temporary defaults domain, fixed dates and fake alerts cover overlap,
duplicate, extension, reload, cancellation, expiry, invalid durations,
denied alerts and unrelated requests. Real alert sound, permission
transitions, recognition and Focus behavior still require hardware.

Xs 18.6 simulator Debug and Release passed, 31 tests passed. Rebuilt and
repeated the timer flow after review fixes. Inspected timer screenshot
with denied permission. Alert tests used only mocks.

### Phase 6 review

Per-request mode is parsed before local actions and applied only to model
requests. Sonnet 4.6 can answer directly. Haiku 4.5 remains the default.
The [Anthropic advisor reference](https://platform.claude.com/docs/en/agents-and-tools/tool-use/advisor-tool)
lists this pairing, beta header advisor-tool-2026-03-01 and tool type
advisor_20260301. Explicit “Consult an advisor” enables one optional
consultation on a comparison with two distinct sources. Cap advisor output
at 1024 tokens and max_uses at one. Keep the existing five-round limit.
No automatic escalation. The advisor sees bounded session and search
content. Keys stay in request headers or provider-specific transports.

Review caught stale phone instructions, possible pre-consultation speech
and repeated search work during fallback. Updated the prompt, use only
text after the last advisor result, and reuse successful search results
within a request. Failed advice is disclosed. Rejected enhanced requests
can continue on Haiku with existing evidence. The sender runs outside the
tool loop and only after the terminal answer.

Offline comparison uses the same keyboard evidence in all three modes.
Fixtures check model selection, budget, pause/resume, error handling,
spoken order and linked summaries. They cannot establish actual answer
quality, account access, token spend or latency. Keep automatic escalation
off pending the mounted comparison and pricing review.

Xs simulator Debug and Release compiled and 34 UI tests passed in the
phase review. Inspected the assisted comparison screenshot. Unsigned iOS
Debug and Release compiled separately. No installation or hardware tests.

### Integrated review

A failed fresh lookup could leave old results selectable. Invalidate phone
selection on new searches, upfront requests and errors while retaining
bounded context for follow-ups. A singular upfront “send it” with multiple
results now asks which one. Added standalone regressions for both.

Final Debug and Release Xs builds passed. A concurrent unsigned build
locked Xcode's database before testing. After it finished, ./ios/test.sh
passed all 34 tests with zero failures on iPhone Xs simulator iOS 18.6,
including the existing face, bezel, mute and conversation regressions.
All four phase screenshots were reviewed. ./ios/check-models.sh passed.
No live Pushover, paid service activation, cloud inference or device test.

### Phase 7 review

The installed test build's exact configuration was unknown. The checkout
had no Tavily key. Capability questions now use configuration flags and
the system prompt shares those flags. Common named place queries go to
Apple Maps local search when web research is unavailable. This route uses
Apple Maps links. Tavily-backed branch research keeps Google directions
and requires a real first search tool call. Neither route invents hours.
Named area takes priority, then the saved desk area. A nearby request
without either can request a one-time fix. Only locality names enter
queries. No background tracking.

Timer confirmation and countdown share the stored deadline. Repeating
uses the full duration including extensions. A foreground chime repeats
every three seconds with a gap for commands. Voice dismissal works only
when listening is enabled. Mute leaves buttons usable. The OS handles
background notifications separately. Pending timers from older installs
lack original duration metadata, so recreate them to enable repeat.
Local timer execution remains independent of providers. Online cloud
speech receives the reply including the timer name. Both speech paths
pause recognition for timer replies. An online cloud voice error leaves
the text visible instead of switching to a different voice.

Video review found an orientation issue and a recording gap during still
frames that showed a relaunch. Rotate the simulator output and convert
held frames to a constant frame rate before trimming. Review also caught
a success message shown as an error after repeat, a misleading restaurant
fixture for a hardware query, technical error messages and a race in the
three-second timer test. Changed that test to five seconds. The MP4 uses
a diagram for the synthetic bezel pixel test. Test speech and location
are scripted, and the video is silent. It cannot verify speaker output,
microphone echo rejection in the room, location permissions or live listings.

Final Xs iOS 18.6 Debug tests and Release build passed. Unsigned generic
iOS Release compiled. 42 XCTest cases passed, plus the standalone model
checks including chime decoding and command variants. Reviewed all 51
labeled segments of the 3m58.5s silent video, including closer sampling of
the timer controls. Scanning 5,724 frames against the expected backdrop
found no visible setup, relaunch or home-screen frames. The first segment
is the synthetic bezel diagram. No live provider or notification tests.
