# Changelog

All notable changes to Alir (formerly Typester) are documented in this file.

## [Unreleased]

## [1.28.0] — 2026-12-05

### Added
- **Use the Whisper models you already have.** Settings → Models → "Your whisper.cpp models" runs whisper.cpp ggml `.bin` files (such as `ggml-small-q5_1.bin`) next to the downloadable WhisperKit models, so there is nothing to download again. Alir finds models in the usual folders (`~/whisper-models`, `~/whisper.cpp/models`, …) and offers them with one click, or you can choose any file with "Add existing model…". The file is checked to be a Whisper model and used where it is: Alir never copies, moves or deletes it, and "Remove" only forgets it.

### Changed
- llama.cpp and whisper.cpp are built per architecture, so Apple Silicon and Intel Macs get ggml's optimized CPU code instead of its generic fallback.

## [1.27.0] — 2026-12-05

### Added
- **On-device dictation, no API key needed.** A new **Local** provider runs OpenAI's Whisper on your Mac with Core ML, so your audio never leaves it. Settings → Models lists Whisper Tiny, Base, Small, Large v3 Turbo and Large v3 Turbo (full), grouped by what suits your Mac, with how well each handles Indonesian, English and Arabic. Install and delete models with one click: downloads show progress, resume after an interruption, are pinned to an exact version and checked against a fingerprint before use, and finish with a checkmark. NVIDIA Nemotron and Parakeet are listed as planned: their Mac runtime needs macOS 14 on Apple Silicon, and Alir still supports macOS 13 and Intel Macs.
- **Dictation cleanup.** Optional, and off by default. It fixes punctuation, removes filler words and stutters, and never translates or answers what you said. Choose where it runs in Settings → Dictation → Cleanup:
  - **On-device** with Qwen 3.5, downloaded from Settings → Models: 2B (1.28 GB, recommended for Apple Silicon with 8 GB or more) or 0.8B (533 MB, for smaller or Intel Macs). It runs inside Alir; nothing is sent anywhere.
  - **Cloud API** with the key you already saved for OpenAI, OpenRouter or xAI, and a cheap, fast default model for each (OpenRouter also takes any model id). Only the finished text is sent, never audio, and only when you choose this option.
  - If cleanup fails or takes too long, your original words are typed instead, so a dictation is never lost or held up. Dictations always paste in the order you spoke them, and if you switch apps while cleanup runs, the text still goes to the app you dictated into.
- **"Add a space after transcription."** A new switch in Settings → Dictation. It is on by default, as before; turn it off if you don't want a trailing space after each dictation.

### Changed
- **Redesigned Settings.** Rounded "bubble" cards and raised, softly animated buttons and switches across every pane, with a new Models pane.

### Fixed
- Re-transcribing a history entry with the Local provider uses the recording's own sample rate.

## [1.26.1] — 2026-12-05

### Fixed
- **A quick tap of the press-to-speak key no longer types a stray word.** Tapping the key without holding it still opened the microphone, and the fraction of a second of room noise could come back as a filler word such as "ya" that was pasted into your app. Now a tap does nothing, and a press shorter than a second is only transcribed if you actually spoke. Longer holds work exactly as before, and the toggle shortcut is unchanged.
- **Using a press-to-speak modifier in a shortcut no longer starts a dictation.** With a key such as Left ⌘ set for press-to-speak, pressing ⌘C or another shortcut quickly is now ignored instead of sending a burst of noise to be transcribed.

## [1.26.0] — 2026-12-05

### Added
- **Typester is now Alir.** New name and a new "airflow" app and menu bar icon. Your permissions, API keys, settings and dictionary carry over: the bundle identifier, Keychain entries and signing identity are unchanged. Updating in-app moves `Typester.app` to `Alir.app`; if you install the new disk image by hand, the old copy is moved to the Trash on first launch.
- **Install help for the unsigned app.** The disk image now includes "Install Alir.txt", and the README and release notes explain how to open Alir the first time (System Settings → Privacy & Security → Open Anyway).
- **New onboarding.** An animated walkthrough. To grant Accessibility you drag the app icon straight into the System Settings list, and Alir notices when the permission turns on.
- **Soniox is the recommended provider.** It is listed first with a "Recommended" badge. Every provider has a "Get an API key" button and a pricing link, and Soniox notes that a $1 top-up covers about 8 hours of live dictation.
- **Support Alir.** A new Settings pane with a GitHub Sponsors link and, for Indonesia, a QRIS code (GoPay merchant) that any e-wallet or banking app can scan.
- **Light mode.** Settings → Appearance → Theme picks System, Light or Dark for the whole app. The floating HUD follows it: a white capsule with a softer voice gradient and dark text in light mode, the near-black capsule in dark mode.
- **Global shortcuts for everything.** Settings → Keyboard Shortcuts binds a key combo to: start / stop dictation (works alongside press-to-speak), paste last transcript (⌃⌥V), copy last transcript, re-transcribe the last recording, show / hide the floating pill (⌃⌥P), teach last transcript, and open Settings (⌃⌥,). Combos another app already owns are flagged instead of firing twice; conflicts are shown inline. Shortcuts also appear next to their menu bar items.
- **Redesigned Settings.** A sidebar with search and grouped panes (General, Appearance, Keyboard Shortcuts, Provider, Dictation, Dictionary, Permissions, Support), grouped cards, and back / forward navigation. The interface uses SF Pro throughout.

### Changed
- **The live caption glides.** Each new word fades in and the line slides left smoothly; while the text fits, the capsule grows around it and stays centred. Older words fade out on the left once the capsule is at full width.
- **The HUD never moves or resizes while you speak.** It used to resize its window on every word, which made it jitter. The window now has a fixed size for the whole dictation and everything animates inside it; it is also click-through outside the capsule.
- **No more waveform, and a much nicer gradient.** The voice gradient is the level meter: blue, violet, pink and a touch of orange rise from the bottom centre of the capsule and climb higher as you speak louder, fading out toward the sides. The thin dark edge around it is gone, and light mode gets the same vivid colours. The microphone FFT that fed the bars is no longer computed.
- **Dictation starts from a small centred pill** showing the app you are typing into, and grows as your words arrive.
- **Your last words show up after you stop.** Real-time providers send their final words after the stop; the caption now keeps them instead of switching to "Transcribing", and stays on screen while the edge beam runs.
- **Hover Stop / Cancel** is a compact centred pair instead of two bars spanning the caption.
- **The voice glow animates at the same speed on 60 Hz and 120 Hz (ProMotion) displays.**
- **Text is pasted sooner after you stop.** Alir no longer waits 300 ms before asking the provider to finish, saves the history entry after the paste instead of before it, and gives up faster on text fields that cannot be read for automatic learning. Soniox async jobs are checked every 0.3 s instead of every second. The HUD's grow, shrink and word animations are also quicker.

### Fixed
- **Starting a dictation while the previous one was still finishing lost the previous one.** Alir now waits for it, for up to 8 seconds.
- **A re-transcribe after cancelling a dictation could hang and block dictation until relaunch.**
- **Opening "Teach last transcript" twice left an orphaned window.**

## [1.25.16] — 2026-11-13

### Fixed
- **Capitals appeared mid-sentence with no period before them.** Casual dropped sentence periods but still capitalized the next word, so text read like “aku pergi ke pasar Terus aku makan”. Capitalization now follows the punctuation that is actually in the pasted text: a word is capitalized at the start of a dictation and after `.`, `?` or `!`, and nowhere else. Dictionary words, acronyms (NASA), mixed-case words (iPhone), “I”, and names that appear capitalized elsewhere in the same dictation keep their capital.
- **With paste-on-pause, every chunk started with a capital.** A chunk that continues a sentence the previous chunk left unfinished now starts lowercase.
- **Numbers and abbreviations were split and capitalized.** “3.5 dollar” became “3. 5 Dollar” and “e.g. apples” became “e. G. Apples”. Decimals, thousands separators, times (10:30) and dotted abbreviations are now left intact.

### Changed
- **Casual asks the transcription provider to capitalize only names, acronyms, and the word after `?` or `!`,** so fewer stray capitals arrive in the first place.

## [1.25.15] — 2026-11-13

### Fixed
- **Idle Typester kept coreaudiod and itself busy (tens of % CPU each) and held the microphone.** Typester pre-warmed an audio engine at launch, after every wake, on every audio configuration change and on every mic change, and kept it between dictations. Reading that engine's input node can loop forever inside AVFAudio against coreaudiod; the watchdog gave up on it but could not stop the spinning thread, so the CPU burn lasted until Typester was quit. Typester now touches CoreAudio only while you dictate: the engine is built when dictation starts and released when it stops.
- **Sleeping during dictation left Typester out of sync.** The recorder stopped on wake but the app still thought it was recording, so the next hotkey press did nothing visible. The session now ends cleanly (speech already captured is still transcribed).

### Changed
- **Soniox now uses STT v6** (`stt-rt-v6` real-time, `stt-async-v6` async). v5 is deprecated by Soniox and is removed on 15 December 2026.
- **The Soniox model name is editable in Settings.** Leave it blank for the built-in default, or type another model name to switch without updating Typester. `endpoint_sensitivity` (documented as v5-only) is sent only to v5 models.

## [1.25.14] — 2026-10-09

### Changed
- **Soniox realtime authenticates when the WebSocket opens.** Soniox will refuse connections that only send the API key in the first message after 15 January 2027. Typester now sends `Authorization: Bearer` on the handshake and leaves `api_key` out of the session config. The key you already saved still works.

## [1.25.13] — 2026-10-03

### Fixed
- **Typester quit when dictation started with a chosen microphone.** The engine is warmed up on the default input and then switched to the saved mic, but AVAudioEngine kept reporting the previous device's sample rate (44.1 kHz) while the new one ran at 48 kHz. Tapping with that stale rate raises an Objective-C exception Swift cannot catch, so the app aborted. The tap now uses the rate the hardware is actually running at, which also stops audio from being resampled from the wrong rate.
- **No more aborts from AVFAudio.** Getting the input node, starting the engine and installing the tap now go through a small Objective-C guard, so a device race or a Mac with no input becomes an error message instead of a crash.
- **The first dictation after launch could come back empty.** Switching the device on the warm engine fired a configuration change that tore the engine down just after recording began. A mic change now builds a fresh engine, and the self-inflicted notification is absorbed before the engine is handed over.
- **A late-starting engine could keep the microphone open** after the 15-second watchdog had given up on it; it is now shut down.
- Two Accessibility force-casts on another app's reply, and an unsynchronised read of the transcription provider from the audio thread, could crash Typester; both are guarded.

### Changed
- **The saved microphone is remembered by its device UID.** CoreAudio's numeric device IDs change across reboots and replugs, so the old setting could silently point at another device. Your current choice is migrated automatically, and the Microphone menu says when the saved mic is not connected.
- **Microphone problems explain themselves.** If speech was captured before a failure, it is transcribed as usual; if nothing usable was captured, an alert says why (no access, mic not responding, mic sending silence) instead of the session stopping silently.

## [1.25.12] — 2026-09-24

### Fixed
- **“OpenRouter” wrapped onto a second line in the provider picker.** The segmented control gives every option an equal share of the width, so with five providers a 12pt label plus 12pt of padding either side no longer fitted. Segments now use 8pt of padding and stay on one line, tightening slightly instead of wrapping.

## [1.25.11] — 2026-09-24

### Fixed
- **The capsule went square as it shrank back to the pill.** The corner radius was derived from the target size — the pill's — while SwiftUI interpolated the frame, so mid-transition the shape was still large but its corners were already tiny, which reads as a rectangle. The shell now draws a *stadium*, taking the radius from its current height on every redraw, and the crop and hit shapes are `Capsule`s that follow their own size. Radius cannot be animated; geometry can.
- **xAI real-time pasted every phrase twice.** The stream finalises a segment and then the utterance carrying the same text, and both were appended. A final repeating the previous one with **no interim text in between** is now dropped; a repeat that follows interim text is a phrase the user really did say again, and is kept.

### Changed
- A stored key now shows as a masked run of dots from the start, so the field looks like it holds something. The dots are a fixed placeholder — reading the real length would mean touching the Keychain just to draw the field.

## [1.25.10] — 2026-09-24

### Fixed
- **The eye button did nothing.** The key field starts empty by design — a stored secret is no longer displayed — so the eye was toggling a field with nothing in it and looked broken. Clicking it now reveals the saved key, read on demand at that moment, and the line underneath says whether you are looking at the stored key or entering a new one. Cancel, Save and Remove clear it again, and editing is judged against the revealed value so revealing a key no longer offers to save something you never changed.

## [1.25.9] — 2026-09-24

### Changed
- **The Keychain prompt now comes to you.** When stored keys cannot be read, Typester asks as soon as it launches instead of waiting for you to find a button in Settings — going to Settings first was poor UX for something macOS wants to ask about anyway. The Settings action stays as a deliberate retry, and starting dictation with an unreadable key prompts too rather than opening Settings. The automatic prompt is offered once, so it cannot nag on every launch.

## [1.25.8] — 2026-09-24

### Fixed
- **A refused Keychain read blocked the app at launch.** 1.25.7 reconciled the stored keys during startup, and reading an item whose ACL does not authorise the build raises a dialog — so the app sat behind a prompt before it had finished starting. Launch-time reads now run with Keychain interaction switched off, which returns `errSecInteractionNotAllowed` immediately instead of asking; an absent item still reports `errSecItemNotFound`, so the two stay distinguishable.
- **There was no way out of a refused read.** With the configured-provider list empty, dictation refused to start for want of a key, so nothing would ever ask again and the keys were unreachable for good. Settings now says a key is stored but unreadable and offers **Allow access to stored keys**, which re-reads with the prompt allowed and then rewrites the item so its ACL belongs to this build — after which the prompts stop.

## [1.25.7] — 2026-09-24

### Fixed
- **Stored API keys showed as empty after 1.25.6** — the keys were never lost, they were just unreachable. Two faults. `SecItemCopyMatching`'s status was thrown away and every failure became `nil`, so a read macOS *refused* looked exactly like “no key here”; the migration then recorded itself as done and never looked again. And the payload could exist while the list of configured providers stayed empty, leaving the UI with nothing to show even though the values were right there. Reads now keep their outcome — `value` / `missing` / `unavailable` — a refused read leaves the migration incomplete so it is retried, only accounts actually read are deleted, the configured list is reconciled from the payload whenever it loads, and the payload is rewritten once so its ACL belongs to this build. That rewrite is what makes the prompts stop for good.
- **A test run emptied the real keychain.** The migration used to run from `load()`, which tests also call, so a `swift test` folded the stored keys into the new item and deleted the originals — writing the bookkeeping into the test bundle's defaults where the app never saw it. The migration is now skipped under XCTest. A new `LegacyKeyMigration` is pure and unit-tested, including the refused-read case that caused this.

## [1.25.6] — 2026-09-24

### Fixed
- **macOS kept asking for your login password.** Every API key was a computed property that read the Keychain on each access, and there was one item *per provider* — so opening Settings fired five reads on appear plus more on every render, and each one could raise the prompt. Keys now live in a single Keychain item, are read at most once per launch, and are cached. Opening Settings and onboarding no longer read a secret at all: whether a key is configured is answered from a stored flag, so neither screen touches the Keychain.
- The key fields no longer display the stored secret. They start empty with a “saved” tick, and **Remove** clears it — which is also why they no longer have to fetch it.

### Changed
- Existing per-provider items are folded into the single payload once, on the first launch after this update. That is the last time macOS may ask, and there is a hint in Settings and onboarding to choose **Always Allow** so it never asks again.

## [1.25.5] — 2026-09-23

### Fixed
- **Clicking the pill brought Typester to the front**, so the field you were dictating into lost its caret, the transcript was attributed to Typester instead of your app, and nothing pasted. The HUD was a plain borderless `NSWindow`: `canBecomeKey = false` only stops a window taking *key* focus — clicking any window still activates its app. The HUD is now an `NSPanel` subclass with the `.nonactivatingPanel` style mask, so clicks reach it without activating Typester, and it also refuses key/main focus and no longer hides on deactivate (a panel hides itself when its app deactivates, and a non-activating panel's app is permanently deactivated). Both halves are needed — either one alone still steals focus.

## [1.25.4] — 2026-09-23

### Fixed
- **The hover actions flickered on and off under the pointer.** Two hit-testable layers were competing for the pointer: the moment the buttons appeared they took the hover away from the capsule surface underneath, which hid them again. The capsule is now a *single* interactive surface, the actions are inert drawings, and a tap is routed to **Stop** or **Cancel** by point — against the same rects that are drawn, covered by `PillActionsLayoutTests`.

### Changed
- The capsule no longer shrinks under the pointer while the actions are showing. It keeps its size and the actions fill it, so there is nothing to chase and no dead space.

## [1.25.3] — 2026-09-23

### Fixed
- **The caption's hover buttons did nothing when clicked.** The gesture layer that gives the capsule its hit area sat on top of them and swallowed every click before it could reach them. The actions now render above it, and the AppKit-drawn capsule no longer accepts mouse events at all.
- **The buttons showed “…” instead of their labels.** They were sized to the caption content rather than to the capsule, so both labels truncated. The actions are now icon-only — a stop square and an × — which reads at a glance and needs no room.

### Changed
- While the hover actions are showing, the capsule pulls in to their footprint (122×36) rather than staying as wide as the transcript, so the bar stays balanced around them instead of leaving dead space either side.

## [1.25.2] — 2026-09-23

### Fixed
- **The caption was dead to the mouse and its buttons were crushed together.** Two separate faults. `NSHostingView` silently imposes its content's *minimum* size on the window, so every explicit frame smaller than the caption was overridden and the window never matched the capsule drawn inside it; and the view's own capsule size was never measured, because the preference it relied on did not propagate out of a `GeometryReader` background — so the capsule stayed pill-sized while the window was caption-sized. The hosting view now contributes only its intrinsic size, and the capsule is derived from the layout directly.
- **Hovering the caption blanked the transcript.** The gesture layer painted a filled shape over the caption to bound its hit area. It now draws nothing and only sets the hit region.
- **The resting pill sat 12 points too low.** An oversized layout inside a smaller window is centred rather than aligned to the bottom, so the pill ended up resting on the Dock instead of 12 points above it. The layout is now pinned to the pill's own footprint while resting.

### Changed
- The resting pill is slimmer — 42×14 rather than 44×24 — with a tighter shadow, and still lifts on hover.

## [1.25.1] — 2026-09-23

### Fixed
- **The pill slid diagonally across the screen as it expanded into the caption.** The window frame was animated while the caption content stayed pinned to its final size inside it, so mid-transition what you saw was a cropped corner of the caption tracking the moving window rather than the pill inflating. The window is now sized once per state and never moves: the capsule grows from the pill's own anchor point, bottom-centre, so the whole transition happens in place.
- **A revealed Dock covered the pill.** With **Automatically hide and show the Dock** on, macOS reports the screen as if the Dock were absent and says nothing when the Dock reveals itself — no notification fires and `NSScreen.visibleFrame` never changes — so the pill sat in the strip the Dock appears in and was hidden the moment it was reached for. When auto-hide is on the pill now reserves the Dock's configured thickness (tilesize, magnification, orientation), so it stays clear whether the Dock is showing or not.

### Changed
- Hovering the caption while dictating now offers **Stop** — finish and paste — next to **Cancel**, which discards. Mouse-only dictation no longer needs the hotkey to finish.
- The resting pill is a plain faint capsule: no logo, no text. It lifts on hover so it stays discoverable.

## [1.25.0] — 2026-09-23

### Added
- **The floating pill now morphs into the caption bar.** The click pill and the live-transcript capsule were two separate floating windows that could drift apart on screen. They are now one HUD: a small capsule that expands into the waveform + live transcript bar the moment dictation starts — by hotkey or by clicking the pill — and shrinks back to the pill when you stop. The transition is animated in place, anchored to the same edge.
- **The pill sits above the Dock, centered, and follows it.** Its resting position is computed from the screen's visible area instead of a hardcoded bottom-right corner, so it clears a pinned Dock, drops when the Dock is auto-hidden, and re-centers when the Dock moves to the left or right. It re-anchors on Dock and display changes without polling.
- **Settings → Floating pill → Position** picks the edge the pill rests against (**Bottom**, **Top**, **Left**, **Right**), always centered along that edge.

### Changed
- The caption bar also respects the Dock now: it used to be placed from the raw screen edge, so a pinned Dock could overlap it.

### Removed
- The separate floating-pill window and its view model, folded into the caption overlay so the two can no longer disagree about position or state.

## [1.24.2] — 2026-09-23

### Fixed
- **Dictation failed on every provider with empty “Failed · App” history and nothing pasted.** With **Focus on my voice** on, capture ran through Apple voice processing, which on some Macs delivers all-zero PCM — every recording was pure digital silence, so Soniox, Deepgram, OpenAI, OpenRouter and xAI all returned nothing. Typester no longer enables voice processing on the mic path at all (the 1.22.3 “start the engine before the tap” mitigation did not hold on these Macs); **Focus on my voice** keeps doing what it says by keeping only the first speaker on Soniox and Deepgram, and noise isolation is left to the macOS mic mode (**Voice Isolation** under Control Center → Mic Mode).
- **The silent-capture watchdog never fired.** It counted *buffers* against a ~60 Hz tap assumption, but Apple's voice processor delivers far fewer, larger buffers, so sustained silence went unnoticed instead of surfacing an error. It now measures silence in seconds, so a genuinely silent mic reports “the microphone is sending silence” instead of silently failing.

## [1.24.1] — 2026-09-23

### Fixed
- **xAI (Grok) dictation failed with "The model `grok-voice-transcribe-2` does not exist or your team does not have access to it".** The app sent a model ID xAI does not recognize. It now uses `grok-voice-transcribe-2.0` for both the **Real-time** and **Async** routes, and passes the model explicitly on the streaming WebSocket URL.

### Added
- Hovering the **Real-time / Async** mode picker (Soniox and xAI) now shows a tooltip noting that real-time transcription costs more.

## [1.24.0] — 2026-09-23

### Added
- **Punctuation styles.** Settings → Dictation → **Punctuation** now offers **Minimal**, **Casual**, **Neutral**, and **Formal**, and applies to every provider — Soniox (real-time and async), Deepgram, OpenAI, OpenRouter, and xAI:
  - **Minimal** strips sentence punctuation and auto-capitalization.
  - **Casual** drops sentence-ending periods but keeps `?`/`!` and abbreviations like `Dr.`.
  - **Neutral** keeps the provider's punctuation (the previous behavior).
  - **Formal** keeps full punctuation and adds a sentence-ending period.
- Each provider is steered natively where its API allows it, then the transcript is normalized locally so the result stays predictable: Soniox receives a `context.general` instruction, OpenAI a transcription `prompt`, Deepgram toggles `punctuate`/`smart_format`, and xAI async skips inverse text normalization for **Minimal**. xAI real-time exposes no formatting knob, so it relies on the same local normalization.

## [1.23.0] — 2026-09-22

### Added
- **xAI (Grok) speech-to-text provider.** Pick **xAI** in Settings or onboarding and choose a mode:
  - **Real-time** streams live text over the xAI WebSocket (`wss://api.x.ai/v1/stt`) with interim results, paste-on-pause, and speaker diarization for **Focus on my voice**.
  - **Async** records locally and uploads a WAV to `POST https://api.x.ai/v1/stt` after you stop (no live text, paste-on-pause disabled).
  - Uses the `grok-voice-transcribe-2.0` model. Dictionary terms are sent as `keyterm` hints, and a language hint enables text formatting.

### Notes
- Add your xAI API key from [console.x.ai](https://console.x.ai/team/default/api-keys) in Settings → xAI; it is stored in the macOS Keychain.

## [1.22.5] — 2026-09-22

### Fixed
- **Words are no longer split apart (`wel come`) in the pasted transcript or the live pill.** The 1.22.4 fix made Soniox token joining provider-aware, but two hardcoded "insert a space" paths were missed: tokens kept after a **Focus on my voice** speaker-filter skip still got a forced boundary space, and the floating pill still used its own space-between heuristic. Both now follow the provider's join policy — Soniox concatenates tokens as-is; Deepgram-style unpadded spans still get a boundary space.
- **Switching STT providers mid-session no longer keeps the old join style.** The session assembler's join style is re-synced whenever the provider changes (and at the start of each dictation), so dictating on Soniox after launching on another provider can no longer space-split words.

### Notes
- Dictate a short line with **Focus on my voice** on — history and the pill should show normal words.

## [1.22.4] — 2026-09-18

### Fixed
- **Transcripts no longer split words** (`Wel com e back to o ur world` → `Welcome back to our world`). Soniox realtime tokens already include spaces at word boundaries; the assembler was inserting an extra space between every unpadded token. Join style is now provider-aware: Soniox concatenates tokens as-is; spaces are only added after a speaker-filter skip (or for Deepgram-style unpadded spans).

### Notes
- Dictate a short English line after updating — history should show normal words.
- Mixed Arabic/English greetings should come through as continuous words, not letter groups.

## [1.22.3] — 2026-09-18

### Fixed
- **Transcriptions no longer fail with empty “Failed · App” history.** Failed sessions were recording **digital silence** (RMS 0) on the mic path when **Focus on my voice** (Apple voice-processing DSP) was on. The audio engine now starts *before* the input tap is installed (VP rewrites the format at start), converts to non-interleaved Int16, and surfaces a clear error if silence persists.
- **Focus on my voice defaults to off.** Re-enable it in Settings → Dictation after a successful dictate if you want DSP + primary-speaker filtering.

### Notes
- Stable-signed 1.22.3 keeps Accessibility / Microphone grants.
- If you still see Failed history entries, check Settings → Dictation → Focus on my voice is off, then dictate again.

## [1.22.2] — 2026-09-18

### Fixed
- **Voice glow stays inside the capsule.** Ported the refined in-capsule glow from `feature/voice-glow`: the colorful gradient paints the pill/caption body (clipped by the capsule), and transcribing shows a border beam on the capsule edges — not a bloom floating outside the plate.
- **Dictation HUDs stay on every macOS Space.** HUD `collectionBehavior` uses `.canJoinAllSpaces` + `.fullScreenAuxiliary` + `.ignoresCycle` (no `.moveToActiveSpace`), so AppKit will not abort and overlays remain visible across Spaces.

### Notes
- Stable-signed 1.22.2 keeps Accessibility / Microphone grants from earlier stable builds.
- Install from the DMG or **Check for Updates…**.

## [1.22.1] — 2026-09-18

### Fixed
- **Onboarding Accessibility crash.** Typester 1.22.0 aborted when step 3 presented the Accessibility helper. AppKit rejects HUD `collectionBehavior` that combined `.moveToActiveSpace` with `.canJoinAllSpaces` or `.stationary`. Overlay windows now use a validated flag set (`.fullScreenAuxiliary` + `.ignoresCycle` + `.moveToActiveSpace`) via `SpaceFollowPolicy`.
- **Single-window Accessibility grant.** Removed the floating drag-helper window. Onboarding, Settings, and permission recovery keep one in-window Typester drag tile and open System Settings — no second Typester window.

### Notes
- Stable-signed 1.22.1 keeps Accessibility / Microphone grants from earlier stable builds.
- Install from the DMG or use **Check for Updates…** in the menu bar.

## [1.22.0] — 2026-09-18

### Fixed
- **Dictation HUDs follow every macOS Space.** The caption capsule, floating pill, learning toast, and accessibility helper stay on the active desktop when you swipe Desktop 1 → 2 → 3. Overlay windows use stronger Space flags (`.moveToActiveSpace` + elevated level), multi-pass reassert after Space transitions, and reassert after Dock/settings activation-policy flips.

### Added
- **Focus on my voice** (Settings → Dictation → Voice focus, default on):
  - Apple voice-processing DSP on the microphone path for all providers (noise / speech-focused capture).
  - On **Soniox** and **Deepgram**, enables speaker diarization and keeps only the **first speaker** after you start dictating, so nearby people’s speech is not pasted into your document.
  - **macOS mic mode** helper: opens Control Center Mic Modes so you can select **Voice Isolation** (best results; macOS does not allow apps to force this mode).
  - OpenAI / OpenRouter still get local voice-processing only (no provider speaker filter).
- **Voice glow** on the floating pill and caption overlay (from main after merging #23): colorful bottom-edge glow that blooms with mic level, traveling beam while transcribing, and Reduce Motion support.

### Notes
- Install from the DMG or use **Check for Updates…** in the menu bar.
- Stable-signed updates keep Accessibility / Microphone grants. Ad-hoc builds may need a one-time re-grant after install.
- For strongest noise rejection, set macOS mic mode to **Voice Isolation** while dictating.

## [1.21.0] — 2026-09-17

### Added
- Voice glow effects on the floating pill and caption overlay (feature-branch release; also included in 1.22.0 main).

## [1.20.1] — 2026-09-13

### Fixed
- Stable signing identity for releases so Accessibility / Microphone permissions survive updates.

## [1.20.0] — 2026-09-11

### Added
- Flexible hotkeys (hold-key sides, custom shortcut combos).
- Filler-word cleanup before paste.
- Floating Wispr-style dictation pill.
- Shotbase-style Accessibility permission setup helper.

## [1.19.4] — 2026-09-10

### Fixed
- Earlier attempt to keep the dictation pill visible on every macOS Space (superseded by the more complete 1.22.0 Space-follow work).

## [1.19.0] — 2026-09-10

### Added
- OpenRouter STT with live transcription models.
