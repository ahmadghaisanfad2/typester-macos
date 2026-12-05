# Alir

<img src="Assets/icon-preview.png" alt="Alir icon" width="128" align="right">

*Alir* is Indonesian for "flow".

[![Tests](https://github.com/ahmadghaisanfad2/alir/actions/workflows/tests.yml/badge.svg)](https://github.com/ahmadghaisanfad2/alir/actions/workflows/tests.yml)

A lightweight macOS menu bar app for speech-to-text dictation using [Soniox](https://soniox.com), [Deepgram](https://deepgram.com), [OpenAI](https://platform.openai.com), [OpenRouter](https://openrouter.ai), or [xAI](https://x.ai).

![Demo](Assets/demo.gif)

## What it does

Alir lives in your menu bar and lets you dictate text directly into any application. Hold a key to speak or toggle recording with a hotkey — your words are automatically typed into the active text field.

**Bring Your Own Key (BYOK)** — Alir connects directly to your chosen speech-to-text provider using your own API key. No middleman, no subscription, no data collection. You pay only for what you use directly to the provider.

Features:
- **Multiple providers** — Choose Soniox, Deepgram, OpenAI, OpenRouter, or xAI for speech recognition
- **On-device dictation** — The **Local** provider runs Whisper on your Mac (Core ML), no API key and no audio leaving the Mac. Install and delete models in Settings → Models, which suggests the best fit for your Mac
- **Your existing Whisper models** — Already have whisper.cpp `.bin` models (for example from another tool)? Alir finds them in the usual folders or lets you pick any file with "Add existing model…" in Settings → Models, and runs them in place: nothing to download again, and the file is never copied, moved or deleted
- **Dictation cleanup** — Optional: fixes punctuation, fillers and stutters before paste, either on-device (Qwen 3.5, downloaded in Settings → Models) or with your saved OpenAI, OpenRouter or xAI key. Falls back to your original words if it fails or is slow
- **Trailing space** — Choose whether each dictation ends with a space (Settings → Dictation)
- **Press-to-speak** — Hold a key to dictate, release to paste (default mode; pick any side of ⌘ ⌥ ⌃ ⇧ or Fn)
- **Toggle mode** — Or use a global hotkey to start/stop recording (triple-tap ⌘⌘⌘ or record any custom shortcut combo)
- **Floating pill** — Optional always-on-top pill: click to start/stop dictation, and it morphs in place into the live caption bar while dictating. Rests centered above the Dock (edge configurable in Settings); hover the caption for **Stop** or **Cancel**
- **Smooth live caption** — Words fade in and the line glides left as you speak; the HUD stays centred and never jumps. A colorful voice gradient shows your mic level
- **Light & dark** — Settings → Appearance: System, Light or Dark, for Settings and the floating HUD
- **Global shortcuts** — Bind combos for start/stop, paste last transcript, copy last, re-transcribe, show/hide the pill, teach, and open Settings (Settings → Keyboard Shortcuts)
- **Cancel with Esc** — Press Escape while dictating to discard the transcript without pasting
- **Filler-word cleanup** — Optional removal of hesitation fillers (uh, um, you know, I mean…) before paste
- **Real-time transcription** — Streaming APIs (Soniox `stt-rt-v6` (model name editable in Settings), Deepgram `nova-3`, OpenAI `gpt-live-transcribe` and related models); xAI offers real-time WebSocket or async batch modes (`grok-voice-transcribe-2.0`); OpenRouter uses batch transcription with a live model catalog
- **OpenAI model picker** — Select `gpt-live-transcribe`, `gpt-transcribe`, `gpt-4o-transcribe`, or `gpt-4o-mini-transcribe`
- **Multilingual** — Soniox/OpenAI/xAI: language hints; Deepgram: auto-detects with multilingual model
- **Microphone selection** — Choose your preferred input device from the menu
- **Custom dictionary** — Add domain-specific words, names, or technical terms (Soniox context / OpenAI keywords / xAI keyterms)
- **Automatic dictionary learning** — Correct a recently pasted transcript and Alir saves safe word/phrase corrections locally for future dictation
- **Teachable corrections** — Use **Teach last transcript…** in the menu to save wrong→right pairs; they replace before paste and feed provider hints
- **Domain / topic context** — Optional context fields in Settings for better domain bias
- **Check for Updates** — Compare against Alir’s GitHub Releases and download the latest DMG
- **Auto-paste** — Transcribed text is automatically pasted into the active application
- **Clipboard keeping** — Optional: keep each transcript on your clipboard so you can ⌘V it again when no text field was focused
- **Secure API key storage** — Your API keys are stored in the macOS Keychain
- **Launch at login** — Start automatically when you log in
- **Shotbase-style permission setup** — Onboarding opens System Settings; drag the in-window Alir icon into the Accessibility list (no second helper window)

## Requirements

- macOS 13 or later
- API key from [Soniox](https://console.soniox.com) (recommended), [Deepgram](https://console.deepgram.com), [OpenAI](https://platform.openai.com/api-keys), [OpenRouter](https://openrouter.ai/keys), or [xAI](https://console.x.ai/team/default/api-keys)

> **Cheap to try:** a $1 Soniox top-up is enough to start. At Soniox's listed $0.12 per hour of real-time transcription that is about 8 hours of live dictation, which lasts weeks of casual use.

## Permissions

Alir requires two macOS permissions:

- **Microphone** — needed to capture your voice for transcription. Without this, the app cannot hear you speak.

- **Accessibility** — needed to paste transcribed text into other applications. Alir simulates ⌘V to insert text at your cursor position. Without this, transcription works but text won't be pasted automatically.

## Installation

1. Download `Alir-x.y.z.dmg` from [Releases](https://github.com/ahmadghaisanfad2/alir/releases/latest)
2. Open the DMG and drag **Alir** onto **Applications**
3. Open Alir from Applications. The first launch is blocked by macOS — see below
4. Alir appears as an icon in your menu bar; follow the setup wizard to choose your provider and enter your API key
5. Grant Microphone and Accessibility permissions when prompted

### "Alir can't be opened" on first launch

Alir is free and open source, but it is **not notarized by Apple** (that needs a paid
Apple Developer account). macOS therefore says it could not verify that "Alir" is free
of malware and refuses to open it the first time. Allow it once, either way:

**System Settings (macOS 15 Sequoia, macOS 26 and later):**
1. Open Alir once and click **Done** in the warning.
2. Open **System Settings → Privacy & Security** and scroll down to **Security**.
3. Next to *"Alir" was blocked to protect your Mac*, click **Open Anyway**.
4. Confirm with **Open Anyway** and your Mac password.

On macOS 15 and later, Control-click → Open **no longer** bypasses this check; use the
steps above. On macOS 13–14, Control-click Alir → **Open** → **Open** still works.

**Terminal (any version):**
```bash
xattr -dr com.apple.quarantine /Applications/Alir.app
```

Only the first launch needs this: in-app updates install without asking again. If you
would rather not trust a prebuilt binary, read the source and
[build it yourself](#building-from-source) — `./scripts/build-release.sh` produces the
same DMG. The DMG also contains an `Install Alir.txt` with these steps.

### Updating

Alir updates itself: menu bar icon → **Check for Updates…** (or Settings → Check for
Updates). The update downloads, installs in place, and relaunches.

**Coming from Typester.** Typester 1.15.0 or newer finds and installs Alir through its
own **Check for Updates…**. That first update keeps the file name `Typester.app`; the
next update renames it to `Alir.app`. Permissions, API keys and settings are kept,
because the bundle identifier (`com.typester.app`) and signing identity did not change.
If you install the DMG by hand instead, quit Typester first; Alir moves a leftover
`Typester.app` to the Trash on first launch.

**Permissions across updates.** Releases signed with the stable signing identity
keep Accessibility and Microphone — no re-grant. If you install an ad-hoc signed
build (for example a CI artifact before the signing secrets were configured),
macOS treats the app as new and drops those grants. In that case Alir shows a
**Fix dictation access** panel (drag the icon into Accessibility, then Relaunch).
After that one-time fix, later stable-signed updates keep the grant.

**One-time migration from Typester 1.15.2 or earlier:** 1.16 introduced a stable
signing identity, so the old Keychain and Accessibility authorization does not
transfer automatically. When Keychain asks about your existing API key, enter
your **Mac login password** and click **Always Allow** (not Allow Once). Then open
**System Settings → Privacy & Security → Accessibility**, remove the old Typester
entry, add the app from `/Applications`, turn it on, and relaunch.
Microphone permission may also need to be confirmed. After both migration steps,
future releases signed with the same stable identity keep these grants.

## Usage

**Press-to-speak mode (default):**
1. Hold the configured key (Fn by default — changeable in Settings)
2. Speak — your words are transcribed in real-time
3. Release the key — text is pasted into the active field

**Toggle mode:**
1. Press triple-Cmd (⌘⌘⌘) or your custom hotkey to start
2. Speak — your words appear in the active text field
3. Press the hotkey again to stop

**Cancel:** Press **Esc** while dictating to discard the current transcript without pasting.

You can switch between modes in Settings. Use the menu bar to select your microphone, preferred languages (Soniox/OpenAI), teach corrections from the last transcript, or access settings.

## Building from source

**Debug build (requires Xcode for SwiftUI UI target):**
```bash
swift build
swift run
```

**Logic-only build (Command Line Tools):**
```bash
swift build --target TypesterCore --build-system native
swift run dictionary-smoke --build-system native
```

**Release build (universal binary + DMG):**
```bash
./scripts/build-release.sh
```

The release script first runs `scripts/build-llama.sh`, which builds llama.cpp (used for on-device dictation cleanup) and whisper.cpp (used to run Whisper ggml `.bin` files the user already has, via Settings → Models → Your whisper.cpp models) as one static library for both architectures, with a single shared copy of ggml. It needs `cmake` and takes about 3 minutes the first time; the result is cached in `Vendor/llama` (git-ignored). Builds without it still work: the cleanup option then reports that on-device cleanup is not part of the build, and only the downloadable WhisperKit models can be used. After adding or removing `Vendor/llama`, run `swift package reset` once (SwiftPM caches the manifest).

This creates a universal binary (arm64 + x86_64), signs it if you have a Developer ID certificate, and packages `Alir.app` into a DMG at `dist/Alir-x.x.x.dmg`. The bundle identifier
(`com.typester.app`), executable name, Keychain/UserDefaults keys, `TYPESTER_*`
environment variables and the "Typester Developer" signing identity keep the old
name on purpose: changing any of them would reset users' permissions, keys or
settings, or break self-update.

**Publish a GitHub Release locally (no Actions minutes):**
```bash
./scripts/publish-release.sh
```

This builds the DMG, then creates (or updates) a `vX.Y.Z` release on GitHub with the DMG attached. In Settings, **Check for Updates** compares the running app to that release and can download the DMG.

**GitHub Actions releases (stable signing):**

CI ad-hoc signs by default, which drops Accessibility/Microphone on every
update. Configure these repository secrets once so Actions builds keep the same
identity as local `setup-signing.sh` builds:

| Secret | Value |
| --- | --- |
| `TYPESTER_SIGNING_P12_BASE64` | `base64 < dist/signing/TypesterDeveloper.p12` |
| `TYPESTER_SIGNING_P12_PASSWORD` | contents of `dist/signing/TypesterDeveloper.p12.pass` |

Then tag/push or run the Release workflow. The first install of a stably signed
CI build may still need one Accessibility re-grant if the previous release was
ad-hoc; after that, updates keep the grant.

**Icons:** `Assets/AppIcon.icns` and `Assets/MenuBarIcon{,@2x}.png` are generated —
edit `scripts/generate-icons.swift` and run `swift scripts/generate-icons.swift`.

Requirements for building:
- Swift 5.9 or later
- Xcode Command Line Tools (full Xcode needed for the SwiftUI UI target)
- `gh` CLI authenticated to the repository (for publish)

## Development

**Debug logging:**
```bash
TYPESTER_DEBUG=1 swift run
```

**Reset app for fresh testing:**
```bash
# Reset permissions
tccutil reset Microphone com.typester.app
tccutil reset Accessibility com.typester.app

# Clear saved settings
defaults delete com.typester.app

# Remove API keys from keychain
security delete-generic-password -s "com.typester.api" -a "api-keys"
```

## Architecture

```
Sources/
├── main.swift                      # App entry point
├── DictionarySmoke/                # CLI smoke checks (no XCTest required)
├── TypesterLogic/                  # Non-UI core (module names keep the pre-rename name)
│   ├── Models.swift                # Data models + DictionaryHelpers
│   ├── PillAnchorPolicy.swift      # Floating pill edge anchoring (Dock-aware, pure)
│   ├── SettingsStore.swift         # UserDefaults + Keychain persistence
│   ├── HotkeyManager.swift         # Global hotkey registration (Carbon Events)
│   ├── PressKeyMonitor.swift       # Press-to-speak key detection (CGEventTap)
│   ├── AudioRecorder.swift         # AVAudioEngine microphone capture
│   ├── STTProvider.swift           # Speech-to-text provider protocol
│   ├── STTClientBase.swift         # Base class for STT WebSocket clients
│   ├── SonioxClient.swift          # Soniox WebSocket streaming (stt-rt-v6 default)
│   ├── SonioxAsyncClient.swift     # Soniox async HTTP transcription
│   ├── DeepgramClient.swift        # Deepgram WebSocket streaming
│   ├── OpenAIClient.swift          # OpenAI Realtime transcription
│   ├── OpenRouterClient.swift      # OpenRouter batch transcription + model catalog
│   ├── XaiClient.swift             # xAI (Grok) WebSocket streaming
│   ├── XaiAsyncClient.swift        # xAI (Grok) async HTTP transcription
│   ├── TranscriptFormatter.swift   # Local punctuation / capitalization cleanup
│   ├── TextPaster.swift            # Clipboard + simulated Cmd+V paste
│   ├── UpdateChecker.swift         # GitHub Releases update check + DMG download
│   ├── KeyboardUtils.swift         # Key code to string conversion
│   ├── AssetLoader.swift           # Asset path finding and loading
│   └── Debug.swift                 # Debug logging utility
└── TypesterCore/                   # SwiftUI UI (needs Xcode / CI macOS image)
    ├── AppDelegate.swift           # Status bar, menu, recording control
    ├── TypesterTheme.swift         # Design tokens + shared components (Codex-style)
    ├── SettingsView.swift          # Sidebar-based settings interface
    ├── OnboardingView.swift        # First-run setup wizard
    ├── TeachDictionaryView.swift   # Teach wrong→right correction UI
    ├── SubtitleOverlay.swift       # Floating pill + live caption HUD (morphs between states)
    └── Exports.swift               # Re-exports TypesterCore logic

Tests/
├── ModelsTests.swift               # Model encoding/decoding tests
├── PillAnchorPolicyTests.swift     # Floating pill edge / Dock anchoring tests
├── KeyboardUtilsTests.swift        # Keyboard utility tests
├── DictionaryHelpersTests.swift    # Correction / context helper tests
├── UpdateCheckerTests.swift        # Version compare + release parsing tests
├── TranscriptFormatterTests.swift  # Local transcript formatting tests
├── STTResponseParsingTests.swift   # STT response parsing tests
├── OpenRouterAPITests.swift        # OpenRouter model / transcript parsing tests
└── XaiAPITests.swift               # xAI request / response helper tests
```

**Local build notes (Command Line Tools only):** macOS CLT may lack SwiftUI macro plugins and XCTest. Use:

```bash
swift build --target TypesterCore --build-system native
swift build --build-system native --product dictionary-smoke
.build/debug/dictionary-smoke
```

Full app UI build and `swift test` require Xcode (or GitHub Actions `macos-26`).
## Support Alir

Alir is free and open source. If it saves you time, you can support it:

- **Anywhere:** [GitHub Sponsors](https://github.com/sponsors/ahmadghaisanfad2)
- **Indonesia:** scan the QRIS code in Settings → Support Alir with GoPay, OVO, DANA, ShopeePay or any banking app

## Credits

Alir began as a fork of [Typester](https://github.com/nickustinov/typester-macos) by Nick Ustinov, released under the MIT License. Thank you, Nick.

## Disclaimer

This project is not affiliated with, endorsed by, or sponsored by Soniox, Deepgram, OpenAI, OpenRouter, or xAI. These are third-party services used for speech recognition.

## License

MIT License

Copyright (c) 2026 Nick Ustinov
Copyright (c) 2026 Ahmad Ghaisan Fadfad

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
