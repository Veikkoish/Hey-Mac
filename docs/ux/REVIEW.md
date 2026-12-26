# UX review log

Reviewer: a separate agent given the drafts and target users, without the
designer's reasoning. High means someone gets stuck, is misled or loses data.

## Drafts, round 1 · not ready

7 high, 11 medium, 4 low. All addressed in the drafts.

| ID | Finding | Change |
|---|---|---|
| H1 | Camera denied was a dead end | Back and Skip on every pairing screen |
| H2 | Pairing had no progress, failure or confirmation | States on both phones, instructions match what the desk shows |
| H3 | Copying the code put it on the wrong phone | Share code sends a link by AirDrop or Messages |
| H4 | Key sharing could be skipped silently | One question with two answers, desk shows waiting and success |
| H5 | Privacy text omitted OpenAI, Tavily, the relay and Apple speech | Same list on both phones, consent per optional service |
| H6 | Key setup assumed developer knowledge | Three steps including billing, out-of-credit state |
| H7 | Delete my data overstated what goes | Says what the other phone, Anthropic and iOS keep |
| M1 | Declining consent led nowhere | Ready screen and chat describe what works, with one button |
| M2 | Speech, camera and location prompts unexplained | Explanations added |
| M3 | Companion useless without key or desk | Place search works in chat without either |
| M4 | Pairing and notifications offered to people without a desk | Asks about a second iPhone first |
| M5 | Mute and settings hidden | Tap beside the face shows both, plus voice |
| M6 | Timers not shown or cancelable | Countdown tap offers Cancel timer |
| M7 | “Cancel” on a finished timer | Stop first, Repeat second |
| M8 | A television could approve actions | Allowing needs a touch, times out to declined |
| M9 | No Back during desk setup | Added |
| M10 | No relay setting | Relay server under Paired iPhone |
| M11 | Missing states | Drawn |

## Drafts, round 2 · not ready

17 of 18 resolved. 1 high and 3 medium new or open.

| ID | Finding | Change |
|---|---|---|
| N1 high | A pairing link from anyone paired without asking | Confirmation names the desk and any pairing it replaces |
| M10 medium | Relay could not be set before pairing | Relay server row always in desk Settings, Change link beside the code, entry screen drawn |
| N2 medium | Desk could wait for a button the phone did not show | Companion reports its answer, desk shows each outcome |
| N3 medium | A stray tap could switch role and unpair | Confirmation before switching, on both roles |

## Drafts, round 3 · ready

All four resolved, nothing new at high or medium.

## Implementation, round 1 · not ready

Real simulator screenshots of both roles. 1 high and 11 medium.

| ID | Finding | Change |
|---|---|---|
| H1 high | Pairing was the main path, but there is no public relay | Typing a key comes first until a relay is known. Relay pages explain it, link the guide and offer a way on without |
| M1 | Desk key page assumed people know API keys | Cost, credit and a code to make the key on another device |
| M2 | “Continue without” looked like the main button while waiting | Waiting line, both buttons secondary |
| M3 | Unanswered questions got lost in a chat | “Not answered · Ask again” |
| M4 | The face alone gave no cue | A hint and activity labels for the first three conversations |
| M5 | Largest text broke chat rows and consent | Titles wrap, buttons follow the text |
| M6 | Desk consent hid half its list | All six services on one screen, Apple speech recognition included |
| M7 | Cancel was unreadable in the desk's alerts | Light appearance while settings are open |
| M8 | Weak contrast | Darker grey, darker wallpaper behind text |
| M9 | Small answers and countdowns on the desk | Larger |
| M10 | Relay errors were jargon | Says what a relay is and what to check, one Try again |
| M11 | A shared key stayed on the desk after unpairing | It goes when the pairing ends |

## Implementation, round 2 · not ready

9 of those 12 resolved in full, M1, M4 and M8 partly. 3 medium.

| ID | Finding | Change |
|---|---|---|
| R1 | “Copy it and paste it here” doesn't work across devices for everyone | Says what copying needs, and the code opens the console here when tapped |
| R2 | Listening, thinking and searching look alike | Labels for the first three conversations in the shell, always on a stand. Hidden while a countdown is on screen |
| R3 | Red error text, empty state and three desk screens too faint | Darker red and grey, dimmed wallpaper |

Also changed: Apple's part in speech recognition is spelled out, a privacy
policy link on the desk, large text on the desk consent page, and web search
wording. Left as is: “Muted · Tap to unmute” and iOS's own grey setting values.

## Implementation, round 3 · ready

All medium findings resolved. Low findings fixed after it: the desk key page says
again where the key stays, its code says it can be tapped, and denied microphone
access names both switches. Left open: a distinct listening face, which needs new
artwork, a fade where large text scrolls on the desk, and the wording of “Muted”.
