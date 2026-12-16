# Hey Mac – Implementation Plan & Tech Stack

## Commit policy

Commit at the end of a phase or when a substantial feature has been tested and
we're happy with it. Group related implementation, tests, documentation and
polish into one commit. Leave individual edits and feedback rounds uncommitted
until that milestone, unless Veikko explicitly requests a commit.
Keep commit messages short, all lowercase and focused on what was implemented.
Use Veikko Kurki’s configured Git identity as the sole author and committer.
Do not add assistant or agent credits, co-author trailers or contributor entries.
Keep unrelated changes and credentials out of commits.

## Current build and next steps

The landscape iPhone app handles Claude replies, optional Tavily search and local or
cloud speech. Say “Hey Mac” or tap the face to open a 45-second follow-up window.
Hold anywhere for two seconds to mute. Headphones and a tap-to-unmute button
appear while muted. The controls and dialogue sit inside the front shell opening.
The idle smile blinks, glances and floats while waiting. Reduce Motion keeps it still.
The shared HeyMac scheme includes offline UI regression tests. Run
`./ios/test.sh` before merging UI changes. See [the test guide](../ios/README.md#offline-ui-regression-tests).

Offline service tests now exercise a disconnected request, partial text and a
delayed tool result after mute. They use synthetic HTTP payloads. The production
client buffers each HTTP reply, so the partial test splits text in Debug.

1. Run the [mounted device checks](MOUNTED_DEVICE_CHECKS.md) for physical fit,
   wake reliability, interruptions, speaker echo and long-running idle power use.
2. Validate the synthetic fixtures against sanitized provider recordings when available.
3. Add approved visual baselines for static states, then expand expressions
   and mouth sync. Keep the existing motion and geometry checks active.

## Optimal Tech Stack

| Layer | Choice | Why |
|-------|--------|-----|
| **LLM** | Claude API (Anthropic) | Your choice; strong reasoning, tool use, streaming. |
| **iOS app** | SwiftUI + native frameworks | Already in use; no cross‑platform tax. |
| **Speech → text** | Speech framework (on-device) | Offline, private; add Whisper/cloud later if needed. |
| **Text → speech** | AVSpeechSynthesizer | Offline, simple; optional cloud TTS later. |
| **Networking** | URLSession + async/await | Built-in, no extra deps. |
| **API client** | Custom thin client to Claude API | REST + SSE for streaming; keep it minimal. |
| **Tools (search, etc.)** | Claude tool use | App executes tools (search API, mail/SMS composers, URLs); no server. |
| **Secrets** | Keychain + config / env | API keys in Keychain; no hardcoding. |

**Backend:** No separate server needed. The app is the backend:
- iPhone calls Claude API directly (API key in Keychain).
- When Claude returns a tool call (e.g. `search_web`, `send_email`), the **app** executes it: call a search API (Tavily, Serper) from the app, use `MFMailComposeViewController` / `MFMessageComposeViewController` for email/SMS, open URLs for "send link to phone" (Shortcuts, Pushover, etc.). Results go back into the conversation as tool results; Claude continues.
- Only add a server if you later need something the device can't do (e.g. long-running jobs, secrets you don't want on device). For search, email, SMS, and opening links, the app can do it all.

---

## Implementation Phases

### Phase 1 – Core assistant (fast path)
**Goal:** Talk → Claude answers → face reacts. Minimal path.

1. **Speech recognition** – Speech framework, on-device. One shot or tap‑to‑talk.
2. **Claude API client** – REST + streaming (SSE). Send transcript, stream response text.
3. **Voice synthesis** – AVSpeechSynthesizer. One voice, default rate.
4. **Expression from context** – Map reply intent to existing expressions (question → questioning, positive → smiley, else → neutral). No new assets.
5. **End-to-end** – Mic → transcript → Claude → stream → TTS + set expression. One screen, minimal UI.

**Outcome:** Usable voice assistant with your face.  
**Order:** (1) → (2) → (3) → (4) → (5).

---

### Phase 2 – Smarter and more reliable

6. **Web search tool** – ✅ Done. Claude `search_web` tool; app calls Tavily (`TAVILY_API_KEY`), feeds results back. No LangChain — native Messages API tool loop in Swift.
7. **Speech fallback** – Optional cloud STT (e.g. Whisper API) when on-device is weak; toggle in settings.
8. **Model switching** – Fast model (e.g. Claude 3 Haiku) by default; “think” or long query → Claude 3.5 Sonnet / reasoning. App chooses model per request.

**Outcome:** Search + better reasoning when needed.

---

### Phase 3 – Rich content and connectivity

9. **Images** – Claude returns “show image: URL”. App fetches and displays; face stays visible (overlay or PiP).
10. **Videos as links** – “Play video” → Claude returns title + URL; send to primary phone (Shortcuts, Pushover, or small companion app).
11. **Connectivity** – Tools: send email, send SMS, upload. App runs them (mail/SMS composers, URL open); Claude decides when to call tools.

**Outcome:** Images in app, video links to phone, simple actions.

---

### Phase 4 – Polish

12. **Mouth sync** – Drive mouth from TTS (volume or visemes). New assets or real-time layer.
13. **More expressions** – Add in `face_states.py`, regenerate, add to enum and intent mapping.
14. **Remote control API** – HTTP server in app (e.g. `/expression`) for Home Assistant.

**Outcome:** Lip-sync, more personality, home automation.

---

## Summary

| Phase | Focus | Stack notes |
|-------|--------|-------------|
| 1 | Talk → Claude → TTS + face | Speech, Claude API, AVSpeechSynthesizer, existing expression system |
| 2 | Search + reasoning | Claude tools, optional Whisper, model routing |
| 3 | Images, links, actions | URL display, push/link to phone, tool implementations |
| 4 | Mouth sync, expressions, API | Animation + TTS, new assets, in-app HTTP |

**Principle:** Ship Phase 1 with Claude + on-device speech/TTS; add tools and content in 2–3; polish (mouth sync, expressions, API) in 4.
