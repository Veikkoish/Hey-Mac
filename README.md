# Hey Mac

Hey Mac turns an old iPhone into a talking face for your desk. It answers
questions, runs timers and sends links to your everyday iPhone, which runs the
same app for typed chat. It was made for a miniature 3D-printed iMac G4 and also
works on any phone stand.

<img src="docs/images/hey-mac.png" width="440" alt="Hey Mac with a smiling blue face on a curved chrome arm and white dome base">

You bring your own [Claude API key](https://platform.claude.com/settings/keys).
OpenAI (a nicer voice) and Tavily (web search) are optional. Keys stay in the
iPhone's Keychain. [What goes where](docs/PRIVACY.md).

The app and enclosure are still in development and not in the App Store yet.
[Browse the current STL files](hardware/Exports).

## Try it

With Xcode 26 and iOS 18.6 or later, open `ios/HeyMac.xcodeproj` and run it, or:

```bash
./ios/run.sh
```

Setup asks how you use the phone:

- **On my desk** is the face. Say “Hey Mac”, or tap it. Pick the printed iMac or
  a regular stand.
- **My everyday iPhone** is chat, past chats and what your desk sends.

Two iPhones on the same Wi-Fi connect directly, with no server. To use them apart
and get notifications, run the [relay](relay/README.md).

## Layout

```
ios/            The app, for both roles
relay/          Server that connects the two iPhones, and the push gateway
docs/           Product plan, UX drafts and reviews, privacy, device checks
animations/     Python scripts for the face animations
hardware/       Printable shell parts
```

[How it's built](docs/PRODUCT_PLAN.md) · [App development](ios/README.md)
