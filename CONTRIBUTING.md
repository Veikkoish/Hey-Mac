# Contributing

Bug reports, printed-shell photos and small, focused changes are all welcome.

## Set up

You need a Mac with Xcode 26. No keys and no server are needed for development:
the app has scripted answers for every state.

```bash
./ios/run.sh
```

This needs an iPhone Xs simulator, or `SIMULATOR` set to the name of one you have.
The UI tests need one on iOS 18.6, and FFmpeg unless you set `TEST_VIDEO=off`. The relay
checks need Node 22 or newer.

[ios/README.md](ios/README.md) explains the launch options and every test script.

## Where things go

- **A new thing it can do** (weather, lists…): `ios/HeyMac/Abilities`. Add it to
  `catalog` for brains and to `AbilityCommand` for plain commands. It then works on
  both phones, with and without a key.
- **A new brain** (another AI provider, your own agent): implement `Brain`
  in `ios/HeyMac/Brain`. Views never know which one is answering.
- **Words and expressions**: read [docs/CHARACTER.md](docs/CHARACTER.md) first.
- **The shell**: the STL files in `hardware/Exports`. The Blender source isn't published yet.

## Rules that keep it trustworthy

1. Anything that sends, spends or changes something outside the app asks first,
   and only a touch can say yes.
2. Explain a permission before iOS asks for it. The app stays useful after a no.
3. Nothing new leaves the phone without a line in [docs/PRIVACY.md](docs/PRIVACY.md) and in
   `Recipients`.
4. The desk face stays a face. No dashboards on it.
5. Never commit keys. `ios/.env` is ignored by Git, keep it that way.

## Before a pull request

```bash
./ios/check-models.sh && ./ios/check-peer.sh
(cd relay && npm test)
```

If you changed a screen, run its UI test and attach a screenshot. If you only had a
simulator, say so.

Report security problems privately to the maintainer, not in an issue.
