# Hey Mac

Hey Mac is a voice assistant built into a miniature, 3D-printed iMac G4. An iPhone XS runs the assistant and displays its animated face.

<img src="docs/images/hey-mac.png" width="440" alt="Hey Mac with a smiling blue face on a curved chrome arm and white dome base">

The app and enclosure are still in development. [Browse the current STL files](hardware/Exports).

## Layout

```
ios/            iOS app and Xcode project
animations/     Python scripts for generating face animations
  assets/       Videos and animation manifest bundled with the app
hardware/       Printable shell parts in Exports/
docs/           Implementation plan and mounted-device checks
```

## Building the app

Copy `ios/.env.example` to `ios/.env` and set `ANTHROPIC_API_KEY` for live replies and `OPENAI_API_KEY` for text-to-speech.
Open `ios/HeyMac.xcodeproj` in Xcode and run the HeyMac scheme on iOS 18.6 or later.

API keys are bundled into the app. Keep builds with personal keys private.
