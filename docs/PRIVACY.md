# Privacy

Hey Mac has no account, no analytics, no ads and no server that collects
anything about you. You connect it to other services with your own keys.

**Draft.** This describes the current code. The publisher should add a contact
address and have it checked before an App Store release.

## What leaves the iPhone, and when

| To | What | When |
|---|---|---|
| Anthropic (Claude) | Your question, recent messages in the same chat, search results, what you asked it to remember, your saved area, and calendar events, reminders or lists when Claude looks them up to answer you | Only after you allow it, and only if you added a key |
| Tavily | Search terms Claude writes for your question | Only if you added a Tavily key |
| OpenAI | The text of each spoken reply | Only if you added an OpenAI key |
| Apple speech recognition | Audio, if this iPhone can't recognize your language by itself | On the desk, while it listens |
| Apple Maps | The place and area you search for | When you ask for a place |
| Apple location services | Your position | When you ask for something “near me” without a saved area, and allow location |
| Open-Meteo | The name of the town and its rounded coordinates | When you ask for the weather or a briefing with a saved area |
| Apple Shortcuts | The name of a shortcut | When you ask for one and confirm it on screen |
| Your other iPhone | What the desk sends you, and your Claude key if you share it | Only when they are paired. Directly over your Wi-Fi, encrypted |
| Your relay server | The same messages, still encrypted | Only if you set one up |
| Apple push service | “Your desk sent something” or “A timer on your desk finished”, plus the encrypted message | Only if you turn on notifications |

These companies handle what they receive under their own terms, on the accounts
your keys belong to. If you allow location, a “near me” search with no
saved area sends your position to Apple once, to get the neighborhood's name. Only that
name is used after that, and no other service gets your position.

## The microphone

In desk mode the app listens for “Hey Mac” while it is open and not muted. What
is said before the phrase is not sent to Claude and not kept. After an answer the
conversation stays open for 45 seconds. Whatever it hears then, from anyone in the room,
counts as a follow-up and may go to Claude. “Thanks” or Mute ends it. It never
listens in the background or in companion mode.

## Calendar, reminders and memory

The app explains why before iOS asks for your calendar or reminders. Plain
requests such as “what's on my calendar” are answered on the iPhone, read aloud
with its own voice, and not sent along with later questions. If you ask Claude
something that needs them, what it looks up goes to Anthropic. The app never changes
your calendar, and adds a reminder only after you say yes.

It remembers only what you ask it to, and what Claude suggests after you say yes.
See and delete that under Settings → Memory and lists. It goes to Claude with your
questions, so that the answers fit you.

## Your two iPhones

They connect directly on the same Wi-Fi. Others on that network can see that the
app is in use there, under a random-looking name that changes daily, and how much
is sent. They can't read it or join without the code from the desk's screen.
Keys stay the same for the life of a pairing. Someone who recorded your
Wi-Fi and later extracted a phone's Keychain could read old messages. Pairing
again makes new keys.

## The relay

Only if you set one up, to use the phones apart.

Messages are encrypted on one iPhone and decrypted on the other. The keys come
from the code you scan, which the relay never sees. The relay does see IP
addresses, times, message sizes and whether a message should notify. It keeps
undelivered messages for up to seven days.

Whoever runs your relay, and the push gateway if it uses one, may keep their
own server logs. If you use someone else's, ask them.

## What stays on your iPhone

- API keys and pairing keys, in the Keychain of this device. They are not in
  iCloud or backups.
- Chats and items from the desk, in the companion's app storage, protected
  while the phone is locked after a restart.
- What you asked it to remember, and your lists.
- Timers, alarms, the saved area and settings.

Apart from the keys, these are part of your iPhone's backup if you have one. Deleting them in
the app doesn't change backups that already exist.

Desk conversations are never saved. They end 45 seconds after you stop talking.

## Deleting

Settings → Delete my data removes everything above from that iPhone and ends the
pairing. A Claude key shared with a desk is removed there when the pairing ends,
as soon as the two phones meet again, or after 90 days without contact. If the other iPhone or the relay can't be reached, the app tells you.
Messages waiting on a relay expire within seven days. The other iPhone keeps its own copies, and
Anthropic, Tavily and OpenAI keep what they already received. Revoke a key on
its provider's website to make sure it stops working everywhere.
