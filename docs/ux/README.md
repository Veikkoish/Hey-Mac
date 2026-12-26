# Hey Mac UX

Two roles in one app. **Desk** is a face you talk to from arm's length.
**Companion** is what you reach for with one thumb: chat, past chats and
whatever the desk sent you.

[Companion mockups](companion.jpg) · [Desk mockups](desk.jpg) ·
[mockup source](mockups.html) · [review log](REVIEW.md)

## Who it is for

- **The maker.** Printed the iMac shell, has an old iPhone spare, comfortable
  creating an API key. Sets the desk up once in hand, then mounts it.
- **The curious iPhone owner.** Found the app in the App Store. No shell, maybe
  no spare phone. Has to learn what an API key is before anything works.
- **The household.** Did not install it. Walks past, says “Hey Mac, set a pasta
  timer” and needs it to work without instructions.

## Principles

1. Useful before configured. The desk's timers and place search on both phones
   need no key and no pairing.
2. Say why before asking. Every permission has a plain explanation first.
3. Every dead end has a button. No state only describes a problem.
4. Desk: readable at 70 cm, usable without touch, nothing extra on the face.
5. Companion: main actions within thumb reach, standard iOS controls.

## Information architecture

```
First launch
└─ Choose role
   ├─ Companion: Privacy → Claude key → Second iPhone? → Pair desk
   │             → Share key → Notifications → Chats
   └─ Desk:      Layout → Privacy → Claude key or iPhone → Microphone → Face
                 Every step has Back and a way to skip it

Companion                     Desk
├─ Chats                      ├─ Face
│  ├─ New message             │  ├─ Reply and transcript
│  ├─ Past chats, search      │  ├─ Timers, alarm
│  └─ Chat: rename, delete    │  ├─ Approval
├─ From desk                  │  └─ Controls: Mute, Settings
│  ├─ Results with links      └─ Settings
│  └─ Finished timers            ├─ Assistant: Claude, web search, voice
└─ Settings                      ├─ This desk: layout, saved area
   ├─ Assistant: Claude, search  ├─ Paired iPhone
   ├─ Paired desk                ├─ Privacy, permissions
   ├─ Notifications              └─ Role, delete my data
   ├─ Privacy
   └─ Role, delete my data
```

Setup steps can be skipped, except choosing a role. Skipped steps reappear as
one clear button where they matter: no key in the chat composer, no pairing in
From desk.

## Flows

**Companion, first run.** Choose “My everyday iPhone” → read who receives what
and allow Claude → three numbered steps to a key, or “Continue without a key” →
“Do you have a second iPhone for your desk?” Yes opens pairing, No goes to
Chats. Notifications are only offered after pairing, since nothing else sends any.

**Desk, first run.** Choose “On my desk” → printed shell or regular stand → who
receives what → get the key from the iPhone, enter one, or skip → microphone and
speech recognition, explained first → a summary of what works right now, how to
start, and how to find mute and settings. The summary changes if the microphone
or Claude was declined.

**Pairing.** The desk shows a code with the relay address in it. The companion
scans it. Without a camera, the desk's “Share code” sends the same code as a
link by AirDrop or Messages, and opening it on the other iPhone asks “Pair with
‘Kitchen desk’?” before anything connects, naming any desk it would replace.
Codes last ten minutes and admit one phone. Both screens then name the other.

**Sharing the key.** After pairing, the companion asks “Use your Claude key on
the desk?” with Share key and Not now. The answer goes back to the desk, which shows
“Claude is connected”, “That iPhone has no Claude key yet” or “The key was not
shared”, always with Enter a key here and Continue without. After adding a
missing key the companion asks the same question again. The same action stays in Settings → Paired desk.

**Sending something to the phone.** “Compare two quiet keyboards and send me
both.” The desk answers aloud, then says it is on the way. The companion gets a
notification with neutral text. Opening it lands on the item in From desk.

**Mute and settings on the desk.** Tap beside the face and two labeled buttons
appear for a few seconds. Holding anywhere for two seconds mutes directly.
“Mute” and “open settings” work by voice. The stand layout shows the buttons
all the time. A muted face wears headphones and keeps both buttons on screen.

**Timers.** Work with no setup. Remaining time stays below the face. Tapping a
timer offers to cancel it. On expiry the desk chimes, with Stop first and
Repeat second. The companion is told too, if paired.

**Approval.** For future agents. Same words everywhere: Allow once, Don't
allow. On the desk anyone can say “no”, but allowing takes a touch, because a
television can say “yes”. Unanswered requests are declined after a minute.

**Changing role.** Settings → Role changes nothing until a confirmation names
what stops, including the pairing. Keys entered there and chats stay.

**Delete my data.** Lists what goes, what the other phone keeps and that iOS
permissions are turned off in iPhone Settings. Asks once more, then returns to
first launch. If the relay can't be reached it says so and offers to try again
or finish anyway, with undelivered data expiring within seven days.

## States

| State | Companion | Desk |
|---|---|---|
| Empty | Example questions that fill the composer | The face itself |
| Not paired | From desk explains the benefit, “Pair desk” | “Send me that” replies with how to pair |
| No key, or declined | Composer still finds places. Other questions show “Connect Claude” | Says what works, shows “Set up Claude” |
| Offline | Banner, question kept, “Try again” | “Offline. Timers still work.” |
| Bad key | “Claude rejected the key”, Update key | Same, opens Claude settings |
| No credit | “Your Claude account is out of credit”, Add credit | Same, points to the Anthropic console |
| Busy | “Claude is busy”, Try again | “Claude is busy. Try again soon.” |
| Relay unreachable | Status row in From desk, retries by itself | Item waits and sends later, and it says so |
| Unpaired by the other phone | “Kitchen desk ended the pairing”, Pair again. Items stay | Settings shows Pair iPhone |
| Code expired or used | Asks for a new code | New code |
| Camera denied | How to use Share code, “Open Settings”, Skip | Not used |
| Notifications denied | Quiet row in From desk with “Open Settings” | Timers still chime on screen |
| Microphone or speech denied | Not used | Names which one, “Open Settings”. Running timers stay visible and can be canceled by touch |
| Location denied | Asks for a town | Asks for a town by voice |
| Approval needed | Card with Allow once and Don't allow | Same. “No” also works by voice |

## Desk legibility

At 70 cm, 17 pt text on an Xs is close to the smallest comfortable size.
Replies use 20 pt or larger and scroll. Buttons are at least 44 pt tall.
In shell mode everything stays 18 pt inside the printed opening.

## Accessibility

Dynamic Type everywhere, with stacked layouts at large sizes. VoiceOver labels
on the face and all icon buttons, announcements when replies finish. State is
never shown by color alone. Reduce Motion stills the face. The hold gesture has
visible, VoiceOver and spoken equivalents.

## Relay

The phones need a relay to reach each other. The address comes from the app's
default or Settings → Relay server on the desk, shown whether or not a phone is
paired and linked from the pairing code. Plain http is refused outside the local
network. Changing the address ends the current pairing. The companion
learns it from the code. Status and connection errors appear in the same place.
