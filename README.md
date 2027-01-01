<div align="center">

<img src="docs/icon.png" width="128" alt="Word Flow icon">

# Word Flow

**Hold a key, speak, release. Your words appear at the cursor.**

Private dictation for the Mac, in almost any app. Your voice and text never leave your computer.

**[Download for Mac](https://github.com/mghhrn/word-flow/releases/latest)**

macOS 26 or later · Apple Silicon · Free and open source

On Windows or Linux? [Download it here](https://github.com/mghhrn/word-flow-linux-windows/releases/latest), or see [its own repository](https://github.com/mghhrn/word-flow-linux-windows).

</div>

## Why Word Flow

- **Private.** Speech recognition runs on your Mac. No account, no analytics, and no transcript history. Recordings are never saved.
- **Fast.** On an M1 Max, text usually arrives within half a second of releasing the key. A 57-second dictation took 0.2 seconds, because Word Flow works while you speak.
- **Works where you type.** Documents, browsers, code editors, the terminal. The text goes in at the cursor, and your clipboard is given back afterwards.
- **94 languages and variants.** English is built in. Download others when you need them, 30 to 40 MB each, and switch with a shortcut.
- **Out of the way.** It lives in the menu bar and listens only while you hold the key.

For the story behind it, read [How I built a free Wispr Flow alternative in two days](https://notesbymahdi.com/blog/building-word-flow/).

## How to use it

1. Click where you want to type.
2. Hold **right Command**, and speak when the small capsule appears.
3. Release. The text appears.

Press Escape while speaking to cancel. If the text ends up in the wrong place, the last transcript is in the menu bar until you quit.

## Make it yours

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/settings-dark.png">
  <img src="docs/settings-light.png" width="440" align="right" alt="The General tab of Word Flow's settings">
</picture>

- **Key:** right Command, right Option, Fn or F13.
- **Microphone:** follow the system, or always use one.
- **Words:** add names and jargon as hints for the recognizer.
- **Apps:** paste, type as keystrokes, or turn dictation off, app by app.
- **Extras:** start sounds, and start at login.

<br clear="right">

## Privacy

- Audio and transcripts stay in memory. They are never written to disk or logs.
- The only network code is the [language downloader](Sources/WordFlowCore/Languages/PackDownloader.swift). It runs only when you click Download, and fetches models from Hugging Face.
- Word Flow refuses to dictate into password fields.
- When it types as keystrokes, it never presses Return, so it can't send a message or run a command for you.

## Install

You need an Apple Silicon Mac (M1 or newer) with macOS 26 or later.

1. Download the disk image from the [latest release](https://github.com/mghhrn/word-flow/releases/latest), open it, and drag Word Flow to Applications.
2. Open Word Flow. macOS says it could not verify the app, because it is not notarized by Apple. Click Done, not Move to Trash.
3. In System Settings > Privacy & Security, scroll down to Security and click Open Anyway next to the message about Word Flow. The button is there for about an hour. If it is gone, repeat step 2.
4. Allow the two permissions Word Flow asks for:
   - **Microphone**: to hear you while the key is held.
   - **Accessibility**: to notice the key and insert the text.

If you would rather not run an app Apple hasn't checked, build it yourself.

### Build from source

You need Apple's Command Line Tools with the macOS 26.5 SDK, and [Homebrew](https://brew.sh).

```bash
brew install rust
git clone https://github.com/mghhrn/word-flow.git
cd word-flow
scripts/build-app.sh
```

The first run also fetches the pinned engine source and the built-in models into `vendor/`. Move `build/Word Flow.app` to `/Applications` and open it.

If you plan to rebuild it, set up [signing](#signing) first, so macOS remembers the permissions.

## Troubleshooting

- **Nothing happens when I hold the key.** Open the menu bar icon and look for a warning row. If Accessibility looks allowed but doesn't work, the app was rebuilt with a different signature: remove Word Flow from the Accessibility list with the minus button, then add it again.
- **"Can't dictate in a secure field" everywhere.** Some app has secure keyboard entry on. Terminal has it in its Terminal menu; password managers sometimes leave it on.
- **The text doesn't appear in one app.** In Settings > Apps, add the app and choose Type. The last transcript is always available from the menu bar.
- **Fn also opens emoji or switches the keyboard.** In System Settings > Keyboard, set "Press 🌐 key to" to Do Nothing.
- **How fast is it?** This shows durations, never text: `/usr/bin/log stream --level info --predicate 'subsystem == "io.github.mghhrn.wordflow"'`

## Development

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

## How it is put together

`Sources/WordFlowCore` holds the parts, each in its own folder: `Hotkey`, `Recorder`, `Engine`, `Inserter`, `Languages`, `Settings`, and `Dictation`, which runs them in order. The engine sits behind the `SpeechEngine` protocol. `Sources/WordFlow` is the interface. `Sources/wordflow-dev` is the developer tool and is never part of the app.

The only network code is `Languages/PackDownloader.swift`.

## Credits

Speech recognition is by [TinyASR](https://github.com/dkaraush/tinyasr), and speech detection by [Silero VAD](https://github.com/snakers4/silero-vad).

## Licence

Copyright 2026 Mahdi Ghaharian. Licensed under the [Apache License 2.0](LICENSE).

The app includes TinyASR and its models (Apache 2.0) and Silero VAD (MIT). `Sources/CTinyASR/include/tinyasr.h` is copied from TinyASR. The full notices are in [Resources/Notices.txt](Resources/Notices.txt) and in the app under Settings > About.
