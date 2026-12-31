# Word Flow

A menu bar dictation app for the Mac. Hold right Command, speak, release, and the text appears at the cursor. Speech recognition runs locally with [TinyASR](https://github.com/dkaraush/tinyasr). Audio and text never leave the Mac.

Needs macOS 26 or later and Apple Silicon.

## Install

Open the disk image, drag Word Flow to Applications, and follow [Read Me First](Resources/Read%20Me%20First.txt), which is also in the disk image. The app is not notarized by Apple, so macOS blocks the first launch until you click Open Anyway in System Settings > Privacy & Security.

## Build

    brew install rust
    scripts/build-app.sh

The first run fetches the pinned engine source and the bundled models into `vendor/`. The result is `build/Word Flow.app`. Move it to `/Applications` if you want it to start at login.

| Script | Purpose |
|---|---|
| `scripts/build-app.sh` | Builds, signs and assembles the app. `CONFIG=debug` is faster while developing |
| `scripts/build-dmg.sh` | Builds the app and packs it into `build/Word-Flow-<version>.dmg` to share |
| `scripts/test.sh` | Unit tests |
| `scripts/record-clips.sh` | Records test clips into `recordings/`, which git ignores |
| `build/release/release/wordflow-dev compare` | Compares ways of feeding the engine on those clips |
| `scripts/screenshots.sh` | Photographs every screen in light and dark mode |
| `python3 -I scripts/generate-catalogue.py` | Regenerates the language list |

Every script sets `SDKROOT` to the macOS 26.5 SDK. With the macOS 27 SDK, SwiftUI's macros don't compile under the Command Line Tools.

## Signing

macOS ties permissions to an app's signature. An ad hoc signature changes with every build, so the permissions are lost each time. Create one certificate to avoid that:

1. Open Keychain Access. In the menu bar choose Keychain Access > Certificate Assistant > Create a Certificate…
2. Name: `Word Flow Signing`. Identity Type: Self-Signed Root. Certificate Type: Code Signing.
3. Click Create, then Done.
4. Run `scripts/build-app.sh`. When macOS asks whether codesign may use the key, enter your password and choose Always Allow.

Keep using the same certificate for every disk image you share, so people keep their permissions when they update.

The script uses the certificate whenever it exists. After switching from ad hoc to the certificate, allow both permissions once more.

## Permissions

- **Microphone**: to hear you while the key is held.
- **Accessibility**: to notice the key and insert the text.

Both are in System Settings > Privacy & Security.

## Troubleshooting

- **Nothing happens when I hold the key.** Open the menu bar icon and look for a warning row. If Accessibility looks allowed but doesn't work, the app was rebuilt with a different signature: remove Word Flow from the Accessibility list with the minus button, then add it again.
- **"Can't dictate in a secure field" everywhere.** Some app has secure keyboard entry on. Terminal has it in its Terminal menu; password managers sometimes leave it on.
- **The text doesn't appear in one app.** In Settings > Apps, add the app and choose Type. The last transcript is always available from the menu bar.
- **Fn also opens emoji or switches the keyboard.** In System Settings > Keyboard, set "Press 🌐 key to" to Do Nothing.
- **How fast is it?** This shows durations, never text: `/usr/bin/log stream --level info --predicate 'subsystem == "io.github.mghhrn.wordflow"'`

## How it is put together

`Sources/WordFlowCore` holds the parts, each in its own folder: `Hotkey`, `Recorder`, `Engine`, `Inserter`, `Languages`, `Settings`, and `Dictation`, which runs them in order. The engine sits behind the `SpeechEngine` protocol. `Sources/WordFlow` is the interface. `Sources/wordflow-dev` is the developer tool and is never part of the app.

The only network code is `Languages/PackDownloader.swift`.

## Licence

Copyright 2026 Mahdi Ghaharian. Licensed under the [Apache License 2.0](LICENSE).

The app includes TinyASR and its models (Apache 2.0) and Silero VAD (MIT). `Sources/CTinyASR/include/tinyasr.h` is copied from TinyASR. The full notices are in [Resources/Notices.txt](Resources/Notices.txt) and in the app under Settings > About.
