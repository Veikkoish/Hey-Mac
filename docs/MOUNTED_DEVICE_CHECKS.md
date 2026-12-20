# Mounted iPhone Xs checks

Run these checks on the assembled unit with the normal build and no test launch
environment. Record the iOS version, build commit, brightness, speaker volume,
power connection and room noise. Mark each check pass, fail or untested.

| Check | Procedure | Expected result |
|---|---|---|
| Fit | Look straight on and from both sides at idle, in a conversation and while muted. | Entire face, headphones, unmute button and reply text remain visible inside the bezel. |
| Wake | Try ten wake phrases from the normal desk position, then ten taps. Speak a question after each. | Each attempt opens one session. No preceding room chatter appears in the question. Record missed and duplicate activations. |
| False wake | Play ordinary speech including “Hey Mackenzie” while in standby. | No conversation starts. |
| Echo | Ask for a long answer at normal volume and again at high volume. Remain silent. | The assistant does not submit its own answer as another question. |
| Speaking mouth | Watch cloud speech, local speech and fallback, including pauses. Try Reduce Motion, a call interruption and mute mid-word. | The smile stays still through loading, follows audible speech and settles in pauses. It resets on stop and stays still with Reduce Motion. Check the lower edge through the shell. |
| Interruptions | With local speech, interrupt a reply. Repeat with cloud speech and mute during playback. | Local speech yields to the new question. Cloud speech pauses recognition during playback. Muting stops speech and dismisses dialogue. |
| Mute | Hold the background for two seconds during search. Say the wake phrase, tap the face, then tap the unmute button. | Headphones stay on through the face tap and delayed reply. Only the button restores standby. |
| Wake revisions | Say a few unrelated words, then “Hey Mac, what time is it?” in one breath. Repeat with “Hey Mackenzie” instead. | Only the question after the wake phrase appears. The similar name stays in standby. |
| Silence and recovery | Leave the phone in standby for several minutes. Wake it, ask a question and try a one-word follow-up. Wait 46 seconds after playback and speak without waking it. | Listening survives idle recognition restarts. The short follow-up works. The last phrase stays off screen. |
| Rapid unmute | Mute mid-reply, unmute immediately and ask a new question. Repeat with each voice path. | The previous reply stays dismissed. Its completion cannot end the new reply. |
| Idle power | Compare equal 30-minute unplugged idle runs with Reduce Motion on and off at fixed brightness. Record battery change and thermal warnings. | The display remains responsive. Record screen sleep, heat or missed wakes and compare energy use in Instruments. |
| Phone selection | With delivery unconfigured, compare two products and say “Send me that”, then “Send me both”. | Clarifies first, then reports missing setup. Leave live testing off pending explicit permission. |
| Places | Ask for a hardware store near Kallio and check the branch address, holiday hours and any stated distance against the store. | No assumed GPS position or ETA. Verify exact Maps destination on receiving phone only after explicit live approval. |
| Named timers | Allow local alerts. Start two timers offline, extend one, mute, relaunch and check remaining times. Cancel just one. Repeat with permission denied. | Only one alert at the revised deadline, no canceled alert. Check sound with the mic active and locked. Denial is spoken honestly. |
| Second opinion | With API access and a cost budget, compare the same product question using default, “Think harder” and “Consult an advisor”. | Time each response, check exact variants and evidence, compare usage and listen for one concise reply. Verify the next question uses the default. Do not send. |
| Capability answers | Ask “What are you able to do?” and “Can you send links to my phone?” | Describes current setup and gives an example. No action starts. |
| Nearby search | Try Helsinki with permission denied, then “near me” using the saved area and a one-time approximate fix. Change the town in a follow-up. | Named area works without GPS. No fabricated places or hours. Verify provider results against real branches. |
| Timer voice | Set a ten-minute pasta timer. Repeat offline and after reconnecting. Remain silent at two speaker levels. | Normal voice when configured online, local voice offline. No stage directions or echo. Countdown remains visible in standby and mute. |
| Alarm controls | Start two short timers. Try Cancel and Repeat, then “dismiss”, “cancel”, “OK”, “thanks” and “repeat”. Try mute and background separately. | One foreground chime loop, prompt silence on dismissal and a full interval on repeat. No stray command or second foreground alert. Check system notification when backgrounded. |
