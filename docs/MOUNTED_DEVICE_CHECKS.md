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
| Interruptions | With local speech, interrupt a reply. Repeat with cloud speech and mute during playback. | Local speech yields to the new question. Cloud speech pauses recognition during playback. Muting stops speech and dismisses dialogue. |
| Mute | Hold the background for two seconds during search. Say the wake phrase, tap the face, then tap the unmute button. | Headphones stay on through the face tap and delayed reply. Only the button restores standby. |
| Idle power | Compare equal 30-minute unplugged idle runs with Reduce Motion on and off at fixed brightness. Record battery change and thermal warnings. | The display remains responsive. Record screen sleep, heat or missed wakes and compare energy use in Instruments. |
