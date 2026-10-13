<p align="center"><img src="design/screens/app-icon.png" width="128" alt="Diktat icon"></p>

<h1 align="center">Diktat</h1>
<p align="center">Free, private, on-device dictation for macOS — English &amp; Norwegian.<br>
Hold <kbd>⌃ Control</kbd>, speak, let go. Clean text appears wherever your cursor is.</p>

<p align="center">
  <img src="design/screens/pill-listening.png" width="270" alt="Listening">
  <img src="design/screens/pill-handsfree.png" width="270" alt="Hands-free">
  <img src="design/screens/pill-hover.png" width="270" alt="Hover to switch language">
</p>

![Home](design/screens/window-home.png)

## Features
- **Hold-to-talk anywhere** — Control (or Fn / Right ⌥ / Right ⌘). Pressing another key while holding cancels, so ⌃C etc. still work.
- **Hands-free** — double-tap <kbd>⌃</kbd> and talk without holding anything. Tap <kbd>⌃</kbd> again (or click ■) to insert, <kbd>Esc</kbd> to cancel. The bar shows a live timer; text goes wherever your cursor is when you stop. Auto-stops after 10 minutes.
- **Floating bar** — thin line when idle; live coral waveform while listening; ✓ when inserted. Hover it to switch **EN ↔ NO**.
- **Put the bar anywhere** — hover it and drag: dashed outlines show the 7 spots it snaps to (the four corners, bottom center, left & right side). Like Willow, it hugs the screen edge — flat against the edge, rounded on the inside. Or pick a spot in Settings.
- **100% local speech-to-text** with [whisper.cpp](https://github.com/ggml-org/whisper.cpp):
  - English / Auto → OpenAI Whisper small
  - Norsk → [NbAiLab nb-whisper-small](https://huggingface.co/NbAiLab/nb-whisper-small) (much better Norwegian)
- **Instant cleanup** — removes fillers (um, uh, eh, øh), stutters and repeated phrases; applies self-corrections
  (*"tirsdag, nei jeg mener onsdag"* → *"onsdag"*, *"to Tom, no wait, to Anna"* → *"to Anna"*); fixes spacing and casing at the cursor.
- **Context-aware** — reads the text around your cursor (Accessibility API) so names are spelled the same way; skips password fields.
- **Personal dictionary** — words and names Whisper should always spell your way.
- **History & stats** — words dictated, words/min, time saved, streak. Stored only on your Mac.
- Optional extra rewrite with Apple Intelligence (on-device; slow on 8 GB Macs).

## Requirements
- Apple Silicon Mac, macOS 26+
- Xcode Command Line Tools (`xcode-select --install`) to build. No Homebrew: whisper.cpp is linked into the app.
- Speech models (about 370 MB, downloaded once, see below)

## Install
```bash
mkdir -p ~/Library/Application\ Support/Diktat
curl -L -o ~/Library/Application\ Support/Diktat/ggml-small-q5_1.bin \
  https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q5_1.bin
curl -L -o ~/Library/Application\ Support/Diktat/ggml-nb-whisper-small-q5_0.bin \
  https://huggingface.co/NbAiLab/nb-whisper-small/resolve/main/ggml-model-q5_0.bin
./build-app.sh            # builds build/Diktat.app and copies it to ~/Desktop
open ~/Desktop/Diktat.app
```
The first build downloads the whisper.cpp framework (pinned by URL and checksum in `Package.swift`), so it needs network access.
Then allow **Microphone** and **Accessibility** (System Settings → Privacy & Security).
The app is ad-hoc signed with a fixed identity, so the permissions survive rebuilds.
`OUT_DIR=/some/dir ./build-app.sh` builds `/some/dir/Diktat.app` and leaves `~/Desktop` alone.

## How it works
1. **Hotkey** – a global `flagsChanged` monitor feeds `HotkeyStateMachine` (hold = push-to-talk, double-tap within 0.35 s = hands-free, tap = stop, Esc = cancel), using the events' own timestamps; the mic opens on the first press so no words are clipped. Polling the hardware key state means a lost key-up can never leave the mic on.
2. **Context** – `AXFocusedUIElement` → value, selected range, ~800 chars before / 200 after the cursor.
3. **Speech-to-text** – a `SpeechEngine`: whisper.cpp linked into the app, with one model context per language family, loaded at launch (and on a language change) and kept warm, so a dictation takes ~0.5 s for a 3-second clip after the first load. It is prompted with your dictionary + the text before the cursor. If the model can't load and `whisper-cli` is installed, that is used instead.
4. **Cleanup** – `RuleCleaner` (deterministic, ~0.2 ms).
5. **Insert** – save clipboard → paste with a synthetic ⌘V → restore clipboard (all types, after a second).

## Project layout
| Path | What |
|---|---|
| `Sources/Diktat/main.swift` | Thin executable (product `Diktat`); calls `DiktatApp.run` |
| `Sources/DiktatCore/App/` | `AppDelegate` (menu bar, hotkey monitors, wiring), paths, logging, hotkey options, dictionary file |
| `Sources/DiktatCore/Dictation/DictationController.swift` | One dictation: record → transcribe → clean → insert, with an explicit state/error model |
| `Sources/DiktatCore/Dictation/HotkeyStateMachine.swift` | Push-to-talk / double-tap hands-free gestures (pure, tested) |
| `Sources/DiktatCore/Dictation/SpeechEngine.swift` · `WhisperEmbeddedEngine.swift` · `WhisperCLIEngine.swift` · `WhisperOutput.swift` | Speech-engine protocol and the engine choice (`makeDefault`, fallback), the in-process whisper.cpp engine, the `whisper-cli` fallback, and output post-processing |
| `Sources/DiktatCore/Dictation/RuleCleaner.swift` · `Cleaner.swift` | Rule-based cleanup, optional Apple Intelligence pass |
| `Sources/DiktatCore/Dictation/Recorder.swift` · `Context.swift` · `Inserter.swift` · `HistoryStore.swift` | Audio, AX context, paste, history file |
| `Sources/DiktatCore/UI/` | Floating bar (`Pill`), main window screens, theme and logo |
| `Tests/DiktatTests/` | Swift Testing suites. Nothing needs a mic or Accessibility; the tests that need a speech model are skipped when it isn't installed (as on CI) |
| `design/` | Logo, concept board, screenshots |

To add another speech engine, conform to `SpeechEngine` and return it from `SpeechEngines.makeDefault()`.

## Development
```bash
swift build                 # debug build of the DiktatCore library and the Diktat executable
swift build -c release
swift test                  # all tests
scripts/test.sh             # same, and works with only the Command Line Tools installed (see below)
```
Tests use [Swift Testing](https://developer.apple.com/documentation/testing). With Xcode selected `swift test` is all you need.
With only the Command Line Tools, plain `swift test` can't find `Testing.framework` (and silently runs nothing), so use
`scripts/test.sh`, which adds the framework paths for you.

Notes on the speech engine:
- whisper.cpp is the prebuilt **v1.9.5** xcframework (release `b5454`), a `binaryTarget` in `Package.swift` with its checksum pinned. To upgrade, change the URL and checksum together, then run the tests.
- `WhisperEmbeddedEngine` is an actor. A `whisper_context` is not thread-safe, so every call goes through it. Contexts are never freed while the app runs.
- The model-backed tests read `~/Library/Application Support/Diktat/` and never write there. They synthesize speech with `say`, so they need macOS.
- Measured on an M-series Mac, `ggml-small-q5_1` for a 3-second clip: first call after launch ~0.5 s (the load is done at launch), warm ~0.5 s. Without prewarm, the first call adds ~1 s for the load.
- Each build of `build-app.sh` runs `swift build -c release` and re-signs the bundle. Use `OUT_DIR` to build somewhere other than `build/` and `~/Desktop`.

Logs go to the unified log: `log stream --level info --predicate 'subsystem == "local.diktat"'` (dictation milestones are also kept for `log show --last 1h --predicate 'subsystem == "local.diktat"'`) (dictated text is redacted as `<private>`).
Debug builds can render UI screenshots: launch with `DIKTAT_UI_SNAPSHOT_DIR=/some/dir` and post the distributed
notification `local.diktat.snapshot`.

## Privacy
No network calls. Audio stays in memory while whisper.cpp transcribes it. Only the `whisper-cli` fallback writes a temp WAV, deleted right after; history and dictionary live in `~/Library/Application Support/Diktat/`.
