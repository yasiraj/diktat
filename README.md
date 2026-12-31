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
- **Floating bar** — a small notch when idle; live coral waveform while listening; ✓ when inserted. Hover it to switch **EN ↔ NO**.
- **Put the bar anywhere** — hover it and drag: outlines show the 7 spots it snaps to (the four corners, bottom center, left & right side). It grows out of the screen edge like a notch, and sits beside the Dock when the Dock is in the way. Or pick a spot in Settings.
- **100% local speech-to-text**:
  - English → [Parakeet Ultra](https://huggingface.co/FluidInference/parakeet-ultra-coreml) on the Neural Engine (Whisper small until it is ready)
  - Auto → OpenAI Whisper small
  - Norsk → [NbAiLab nb-whisper-small](https://huggingface.co/NbAiLab/nb-whisper-small) (much better Norwegian)
- **Instant cleanup** — removes fillers (um, uh, eh, øh), stutters and repeated phrases; applies self-corrections
  (*"tirsdag, nei jeg mener onsdag"* → *"onsdag"*, *"to Tom, no wait, to Anna"* → *"to Anna"*); fixes spacing and casing at the cursor.
- **Context-aware** — reads the text around your cursor (Accessibility API) so spacing, casing and (with Whisper) names match it; skips password fields.
- **Personal dictionary** — words and names Diktat should always spell your way. Add what it mishears after a colon: `GitHub: git up, get hub`.
- **History & stats** — words dictated, words/min, time saved, streak. Stored only on your Mac.
- Optional extra rewrite with Apple Intelligence (on-device; slow on 8 GB Macs).

## Requirements
- Apple Silicon Mac, macOS 26+
- Xcode Command Line Tools (`xcode-select --install`) to build. No Homebrew: whisper.cpp and FluidAudio are linked into the app.
- Speech models (about 1 GB, downloaded once, see below)

## Install
```bash
scripts/download-models.sh   # three models from pinned revisions, each checked against its SHA-256
./build-app.sh            # builds build/Diktat.app and copies it to ~/Desktop
open ~/Desktop/Diktat.app
```
The first build downloads the whisper.cpp framework (pinned by URL and checksum) and FluidAudio (pinned to an exact version) as set in `Package.swift`, so it needs network access.
Then allow **Microphone** and **Accessibility** (System Settings → Privacy & Security).
The app is ad-hoc signed with a fixed identity, so the permissions survive rebuilds.
`OUT_DIR=/some/dir ./build-app.sh` builds `/some/dir/Diktat.app` and leaves `~/Desktop` alone.

## How it works
1. **Hotkey** – a global `flagsChanged` monitor feeds `HotkeyStateMachine` (hold = push-to-talk, double-tap within 0.35 s = hands-free, tap = stop, Esc = cancel), using the events' own timestamps; the mic opens on the first press so no words are clipped. Polling the hardware key state means a lost key-up can never leave the mic on.
2. **Context** – `AXFocusedUIElement` → value, selected range, ~800 chars before / 200 after the cursor.
3. **Speech-to-text** – a `SpeechEngine` chosen by language. English uses Parakeet Ultra through FluidAudio; Auto uses Whisper small and Norsk uses nb-whisper, both through whisper.cpp. Core ML compiles Parakeet for the Neural Engine on the first load (about a minute, and again whenever macOS has dropped the compiled copy, e.g. after an update). Meanwhile, and if its model is missing or fails, English uses Whisper small. Only the model the current language needs stays loaded, except that Parakeet is kept for 10 minutes after you switch away from English. Whisper is prompted with your dictionary + the text before the cursor; Parakeet takes no prompt, so `VocabularyCorrector` applies your dictionary to the text afterwards.
4. **Cleanup** – `RuleCleaner` (deterministic, ~0.2 ms).
5. **Insert** – save clipboard → paste with a synthetic ⌘V → restore clipboard (all types, after a second).

## Project layout
| Path | What |
|---|---|
| `Sources/Diktat/main.swift` | Thin executable (product `Diktat`); calls `DiktatApp.run` |
| `Sources/DiktatCore/App/` | `AppDelegate` (menu bar, hotkey monitors, wiring), paths, logging, hotkey options, dictionary file |
| `Sources/DiktatCore/Dictation/DictationController.swift` | One dictation: record → transcribe → clean → insert, with an explicit state/error model |
| `Sources/DiktatCore/Dictation/HotkeyStateMachine.swift` | Push-to-talk / double-tap hands-free gestures (pure, tested) |
| `Sources/DiktatCore/Dictation/SpeechEngine.swift` · `LanguageRouter.swift` · `ParakeetEngine.swift` · `WhisperEmbeddedEngine.swift` · `WhisperCLIEngine.swift` · `WhisperOutput.swift` | Speech-engine protocol and the engine choice (`makeDefault`, fallback), the in-process whisper.cpp engine, the `whisper-cli` fallback, and output post-processing |
| `Sources/DiktatCore/Dictation/RuleCleaner.swift` · `Cleaner.swift` | Rule-based cleanup, optional Apple Intelligence pass |
| `Sources/DiktatCore/Dictation/Recorder.swift` · `Context.swift` · `Inserter.swift` · `HistoryStore.swift` | Audio, AX context, paste, history file |
| `Sources/DiktatCore/UI/` | Floating bar (`Bar/`), main window screens, theme and logo |
| `Tests/DiktatTests/` | Swift Testing suites. Nothing needs a mic or Accessibility; the tests that need a speech model are skipped when it isn't installed (as on CI) |
| `Sources/DiktatCore/Bench/` · `Sources/DiktatBench/` | Benchmark harness and WER/CER metrics (`DiktatBench`); see [Benchmark](#benchmark) |
| `design/` | Logo, concept board, screenshots |

To add another speech engine, conform to `SpeechEngine` and return it from `SpeechEngines.makeDefault()`. To benchmark it, add one line to the registry in `Sources/DiktatBench/main.swift`.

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
- `WhisperEmbeddedEngine` is an actor. A `whisper_context` is not thread-safe, so every call goes through it. A context is freed when the current language no longer needs it.
- The model-backed tests read `~/Library/Application Support/Diktat/` and never write there. They synthesize speech with `say`, so they need macOS.
- Measured on an M-series Mac, `ggml-small-q5_1` for a 3-second clip: first call after launch ~0.5 s (the load is done at launch), warm ~0.5 s. Without prewarm, the first call adds ~1 s for the load.
- Each build of `build-app.sh` runs `swift build -c release` and re-signs the bundle. Use `OUT_DIR` to build somewhere other than `build/` and `~/Desktop`.

Logs go to the unified log: `log stream --level info --predicate 'subsystem == "local.diktat"'` (dictation milestones are also kept for `log show --last 1h --predicate 'subsystem == "local.diktat"'`) (dictated text is redacted as `<private>`).

### Benchmark
`DiktatBench` measures word and character error rates per language and kind, hallucinations on silence, cleanup
quality on filler clips, and latency (wall time and real-time factor). It needs the models (and whisper-cli for `--engine cli`), so it is
not part of `swift test`. Results and method: [docs/benchmark.md](docs/benchmark.md).

```bash
swift run -c release DiktatBench --corpus <dir>                        # all clips; prints a summary
swift run -c release DiktatBench --corpus <dir> --language no --kinds technical,filler --threads 4 --runs 3
swift run -c release DiktatBench --corpus <dir> --prompt-file prompt.txt --out bench-out   # report.md + results.json
```

Options: `--engine parakeet|embedded|cli` (default `cli`; names come from the registry in `Sources/DiktatBench/main.swift`), `--manifest <file>`
(default `<corpus>/manifest.jsonl`), `--kinds normal,short,long,technical,filler,silence`, `--runs N` (latency pools all runs).

To benchmark your own recordings, use the same manifest format: one JSON object per line with `file` (relative to
`--corpus`), `language` (`en` or `no`), `voice` (any label, e.g. `me`), `reference` (the words actually said), an optional
`cleaned_reference` for filler clips, and `kind`. Convert audio to 16 kHz mono 16-bit WAV first:

```bash
ffmpeg -i memo.m4a -ac 1 -ar 16000 -c:a pcm_s16le ~/recordings/en/memo.wav
swift run -c release DiktatBench --corpus ~/recordings --manifest ~/recordings/manifest.jsonl --out ~/recordings/out
```

Keep your recordings and transcripts out of the repository.

Logs go to the unified log: `log stream --predicate 'subsystem == "local.diktat"'` (dictated text is redacted as `<private>`).
Debug builds can render UI screenshots: launch with `DIKTAT_UI_SNAPSHOT_DIR=/some/dir` and post the distributed
notification `local.diktat.snapshot`.

## Privacy
No network calls: models are only read from disk, and FluidAudio runs in offline mode, which makes its downloader refuse. Only `scripts/download-models.sh`, which you run yourself, downloads anything. Audio stays in memory while it is transcribed. Only the `whisper-cli` fallback writes a temp WAV, deleted right after; history and dictionary live in `~/Library/Application Support/Diktat/`.

## Credits
- [Parakeet Ultra](https://huggingface.co/FluidInference/parakeet-ultra-coreml) by moondream, a further training of NVIDIA's Parakeet TDT 0.6B v3, converted to Core ML by FluidInference. CC-BY-4.0.
- [FluidAudio](https://github.com/FluidInference/FluidAudio) by FluidInference. Apache-2.0.
- [whisper.cpp](https://github.com/ggml-org/whisper.cpp) (MIT), running OpenAI's Whisper small.
- [nb-whisper-small](https://huggingface.co/NbAiLab/nb-whisper-small) by the National Library of Norway (NbAiLab). See the model card for its licence.
