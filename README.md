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
- Xcode Command Line Tools (`xcode-select --install`)
- [Homebrew](https://brew.sh)

## Install
```bash
brew install whisper-cpp
mkdir -p ~/Library/Application\ Support/Diktat
curl -L -o ~/Library/Application\ Support/Diktat/ggml-small-q5_1.bin \
  https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q5_1.bin
curl -L -o ~/Library/Application\ Support/Diktat/ggml-nb-whisper-small-q5_0.bin \
  https://huggingface.co/NbAiLab/nb-whisper-small/resolve/main/ggml-model-q5_0.bin
./build-app.sh            # builds build/Diktat.app and copies it to ~/Desktop
open ~/Desktop/Diktat.app
```
Then allow **Microphone** and **Accessibility** (System Settings → Privacy & Security).
The app is ad-hoc signed with a fixed identity, so the permissions survive rebuilds.

## How it works
1. **Hotkey** – a global `flagsChanged` monitor feeds `HotkeyStateMachine` (hold = push-to-talk, double-tap within 0.35 s = hands-free, tap = stop, Esc = cancel), using the events' own timestamps; the mic opens on the first press so no words are clipped. Polling the hardware key state means a lost key-up can never leave the mic on.
2. **Context** – `AXFocusedUIElement` → value, selected range, ~800 chars before / 200 after the cursor.
3. **Speech-to-text** – 16 kHz mono WAV → `whisper-cli`, prompted with your dictionary + the text before the cursor.
4. **Cleanup** – `RuleCleaner` (deterministic, ~0.2 ms).
5. **Insert** – save clipboard → paste with a synthetic ⌘V → restore clipboard.

## Project layout
| Path | What |
|---|---|
| `Sources/Diktat/AppDelegate.swift` | Dictation flow, hotkey, menu bar |
| `Sources/Diktat/Pill.swift` | Floating bar (states, waveform, hover language chip, drag-to-snap positions) |
| `Sources/Diktat/HotkeyStateMachine.swift` | Push-to-talk / double-tap hands-free gestures (pure, tested) |
| `Sources/Diktat/MainWindow.swift` | Home, History, Dictionary, Settings |
| `Sources/Diktat/Theme.swift` | Palette, logo (drawn in SwiftUI), icon renderer |
| `Sources/Diktat/Recorder.swift` · `Transcriber.swift` · `RuleCleaner.swift` · `Context.swift` · `Inserter.swift` | Audio, whisper.cpp, cleanup, AX context, paste |
| `Tests/rulecleaner_test.swift` · `Tests/hotkey_test.swift` | Cleaner and hotkey tests (no Xcode needed) |
| `design/` | Logo, concept board, screenshots |

Run the tests:
```bash
swiftc -parse-as-library -o /tmp/rctest Sources/Diktat/Context.swift Sources/Diktat/RuleCleaner.swift Tests/rulecleaner_test.swift && /tmp/rctest
swiftc -parse-as-library -o /tmp/hktest Sources/Diktat/HotkeyStateMachine.swift Tests/hotkey_test.swift && /tmp/hktest
```

## Privacy
No network calls. Audio is written to a temp file for whisper.cpp and deleted right after; history and dictionary live in `~/Library/Application Support/Diktat/`.
