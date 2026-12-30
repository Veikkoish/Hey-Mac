# Hey Mac

**A tiny iMac G4 that sits on your desk, looks at you and answers.**

Hey Mac turns an old iPhone into a desk companion with a face. It smiles, thinks,
listens with wide eyes and winks when you say goodbye. Print the shell, drop in an
iPhone XS and plug it in. Or stand any iPhone on a stand.

<img src="docs/images/hey-mac.png" width="440" alt="Hey Mac with a smiling blue face on a curved chrome arm and white dome base">

## What it does

| Say | It |
|---|---|
| “Hey Mac, good morning” | Greets you with the weather and your day |
| “Set a pasta timer for nine minutes” | Counts down on the face, several at once |
| “No, fifteen” or “undo that” | Fixes what it just did |
| “Wake me on weekdays at 6:30” | Rings while the app is open, and dims itself at night |
| “Add milk and eggs to my shopping list” | Keeps your lists, and you tick them off on your phone in the shop |
| “Remind me to take out the bins every Monday at eight” | Asks first, then adds it to Reminders |
| “Remember that I'm allergic to nuts” | Remembers, until you delete it |
| “Run the good night shortcut” | Runs any Apple Shortcut you made, lights and music included ([recipes](docs/SHORTCUTS.md)) |
| “Find a quiet café near me” | Finds places, with directions for your phone |
| “Compare these two keyboards” | Reads the web and tells you which and why (with a Tavily key) |
| “Send me that” | Puts the links on your everyday iPhone |

Timers, alarms, lists, reminders, calendar, weather and shortcuts work without any key. For questions
you bring your own [Claude API key](https://platform.claude.com/settings/keys)
and pay Anthropic directly. OpenAI (a nicer voice) and Tavily (web search) are optional.

There is no account and no server of ours. Keys stay in the iPhone's Keychain,
and it asks before it touches your Reminders or runs a shortcut.
[What goes where](docs/PRIVACY.md).

## Make one

1. **Get the app running.** With Xcode 26 and iOS 18.6 or later, open
   `ios/HeyMac.xcodeproj`. Select the HeyMac target, then Signing & Capabilities: pick your own
   team and change the bundle identifier to one of your own. Choose your iPhone and press Run. A free Apple ID is enough, but
   then the app has to be installed again every seven days.
2. **Follow the setup on the phone.** It asks how you use this iPhone:
   **On my desk** is the face, **My everyday iPhone** is chat and what your desk sends.
3. **Pair the two** if you have both. On the same Wi-Fi they connect directly, with no
   server. To use them apart and get notifications, run the [relay](relay/README.md).
4. **Print the shell** when you like it: [build guide](docs/BUILD.md).

No iPhone at hand? `./ios/run.sh` starts it in an iPhone Xs simulator. Add one in Xcode first, or set
`SIMULATOR` to the name of one you have.

## Status

In development, not in the App Store. The parts that need a real microphone, camera or
two real phones are [listed for checking](docs/MOUNTED_DEVICE_CHECKS.md).

## Look inside

```
ios/            The app, for both roles
relay/          Optional server for use away from home, and the push gateway
docs/           Build guide, character, privacy, product plan, UX, release
hardware/       Printable shell parts
animations/     The first drafts of the face
```

[App development](ios/README.md) · [Contribute](CONTRIBUTING.md) ·
[Its character](docs/CHARACTER.md) · [How it's built](docs/PRODUCT_PLAN.md)

## License

The code is [MIT](LICENSE). The printable parts in `hardware/` are
[CC BY-NC-SA 4.0](hardware/LICENSE.md): free to print, share and change, but not to sell.

A hobby project, not affiliated with or endorsed by Apple.
