# Hey Mac

A miniature iMac G4 desk assistant: an iPhone running a face-animation app, mounted in a 3D-printed G4 shell.

## Target hardware

**The build target is an iPhone Xs running iOS 18.7.7.**

Everything is sized for that device. The animation assets are rendered at 2436×1126 to match its
landscape screen, and the app is iPhone-only (`TARGETED_DEVICE_FAMILY = 1`), landscape-only. The
Xcode deployment target is iOS 18.6, which is deliberately a little below 18.7.7 so point releases
don't require a project change.

Note that iPhone Xs is not the same as iPhone X. The iPhone X tops out at iOS 16.7.x and cannot run
this build.

## Layout

```
ios/            Xcode project (HeyMac.xcodeproj) — the app itself
animations/     Python generators that render the face animations
  assets/       generated output: videos/ + animations_manifest.json (bundled into the app)
hardware/       Blender sources, STL exports and renders for the G4 shell
docs/           notes, implementation plan, assistant prompt
```

## Building the app

Open `ios/HeyMac.xcodeproj` and run. The app bundles `animations/assets/videos/` and
`animations/assets/animations_manifest.json` via folder references, so regenerating animations is
picked up on the next build without touching the project file.

## Run and test from Terminal

Start in the iOS directory. From the repository root, run `cd ios`. On this Mac,
this command works from any directory.

```bash
cd "$HOME/Desktop/Hey Mac/ios"
```

### Launch the app in Simulator

```bash
./run.sh
```

### Run the full UI test suite

```bash
./test.sh
```

The tests simulate speech and API responses, so they run offline without API keys.
Both scripts default to an iPhone Xs simulator running iOS 18.6.

### Watch tests and review screenshots

```bash
open -a Simulator
open HeyMac.xcodeproj
```

In Xcode, select the HeyMac scheme and iPhone Xs simulator. Press **⌘U** to run
the suite and watch it in Simulator. Press **⌘9** to open the Report navigator,
select the latest test run, and expand a test to review its screenshot attachments.

## Regenerating animations

```bash
cd animations
python3.11 -m venv .venv
./.venv/bin/pip install -r requirements.txt
./.venv/bin/python generate_all_assets.py
```

Requires `ffmpeg` and `cairo` (`brew install ffmpeg cairo`). Output lands in `animations/assets/`.
Intermediate PNG frames are large and git-ignored; the videos and manifest are tracked.
