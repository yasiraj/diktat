import Foundation

/// Turns recorded audio into raw text. The app talks to this and never to a concrete engine, so the engine
/// can change (in-process whisper.cpp now, the whisper-cli subprocess as a fallback) without touching the app.
public protocol SpeechEngine: Sendable {
    /// `samples` are 16 kHz mono floats; `language` is "en", "no" or "auto"; `prompt` biases spelling
    /// (personal dictionary + text near the cursor). Returns trimmed text, "" for silence or noise.
    func transcribe(samples: [Float], language: String, prompt: String) async throws -> String
    /// Gets whatever `language` needs ready (e.g. loads its model) before the first dictation.
    func prewarm(language: String) async
    /// Called while the user is still talking (and after wake from sleep): bring an idle model back to speed so
    /// the transcription that follows doesn't pay for it. Must return at once if the model was used recently.
    func warmUp(language: String) async
    /// Frees models that `language` doesn't need; nil frees all. They load again on next use.
    func unload(keeping language: String?) async
}

extension SpeechEngine {
    /// An engine with nothing to page in only needs its model loaded.
    public func warmUp(language: String) async { await prewarm(language: language) }
    public func unload(keeping language: String?) async {}
}

enum SpeechEngines {
    /// The one place the app chooses its engines: Parakeet for English, whisper.cpp in-process otherwise.
    static func makeDefault() -> any SpeechEngine {
        LanguageRouter(parakeet: ParakeetEngine(), whisper: whisper())
    }

    /// If the in-process model won't load, dictation falls back to whisper-cli, but only when it is installed;
    /// it isn't required.
    private static func whisper() -> any SpeechEngine {
        let embedded = WhisperEmbeddedEngine()
        guard let cli = WhisperCLIEngine.locateCLI() else { return embedded }
        return FallbackSpeechEngine(primary: embedded, fallback: WhisperCLIEngine(cliPath: cli))
    }
}

/// Transcribes with `primary`; if `primary` can't load or run its model, transcribes with `fallback` instead.
struct FallbackSpeechEngine: SpeechEngine {
    let primary: any SpeechEngine
    let fallback: any SpeechEngine

    func transcribe(samples: [Float], language: String, prompt: String) async throws -> String {
        do {
            return try await primary.transcribe(samples: samples, language: language, prompt: prompt)
        } catch let primaryError as SpeechEngineError where primaryError.allowsFallback {
            Log.dictation.error("embedded whisper failed; falling back to whisper-cli")
            do {
                return try await fallback.transcribe(samples: samples, language: language, prompt: prompt)
            } catch {
                throw primaryError  // the embedded engine's message is the one that says how to fix it
            }
        }
    }

    func prewarm(language: String) async {
        await primary.prewarm(language: language)
    }

    func warmUp(language: String) async {
        await primary.warmUp(language: language)
    }

    func unload(keeping language: String?) async {
        await primary.unload(keeping: language)
    }
}

enum SpeechEngineError: LocalizedError, Equatable {
    case cliNotFound
    case modelMissing(String)
    case modelLoadFailed(String)
    case inferenceFailed(Int32)
    case processFailed(Int32)

    /// Load and inference failures are worth retrying with another engine; a missing model isn't.
    var allowsFallback: Bool {
        switch self {
        case .modelLoadFailed, .inferenceFailed: true
        default: false
        }
    }

    var errorDescription: String? {
        switch self {
        case .cliNotFound: "whisper-cli not found."
        case .modelMissing(let name): "Speech model missing: \(name). Download it as described in the README."
        case .modelLoadFailed(let name): "Couldn't load the speech model \(name). The file may be damaged; download it again."
        case .inferenceFailed(let code): "Transcription failed (whisper.cpp error \(code))."
        case .processFailed(let status): "whisper-cli exited with \(status)"
        }
    }
}

/// Near-silence is never sent to a model: Whisper writes words for it ("you", "kanskje", "bitter").
/// Every engine can check this before transcribing.
enum SilenceGate {
    /// The gate for Whisper: RMS of 16 kHz mono samples (full scale is 1). Recorded speech on a MacBook mic has a
    /// loudest 250 ms of 0.038 to 0.088, halving with every 6 dB quieter, so 0.016 keeps speech down to about
    /// -7 dB. Whisper writes words for noise, and a single loud click measures 0.0158, so it is not lower.
    static let threshold: Float = 0.016
    /// Parakeet wrote nothing for 24 clips of noise, hum, breathing, key clicks and music even with no gate, so
    /// this only skips what is practically digital silence. Speech 24 dB quieter than recorded is still above it.
    static let parakeetThreshold: Float = 0.002
    /// Measured over the loudest 250 ms (shorter than a word, long enough that one click stays quiet), not the whole take: a few quiet words in a long hands-free recording
    /// average far below the threshold but still peak above it.
    static let window = 4_000

    static func isSilent(_ samples: [Float], threshold: Float = SilenceGate.threshold) -> Bool {
        var start = 0
        repeat {
            if Recorder.rms(Array(samples[start..<min(start + window, samples.count)])) >= threshold { return false }
            start += window / 2
        } while start + window / 2 < samples.count
        return true
    }
}

/// Where the Whisper model files live. Shared by every engine.
enum Transcriber {
    /// NbAiLab's model is far better at Norwegian but always assumes Norwegian (and translates English),
    /// so it's only used when the user picks Norsk. English and auto-detect use OpenAI's multilingual model.
    static let norwegianModelName = "ggml-nb-whisper-small-q5_0.bin"
    static let multilingualModelName = "ggml-small-q5_1.bin"

    static func model(for language: String, in directory: URL = AppPaths.support) -> URL {
        directory.appendingPathComponent(language == "no" ? norwegianModelName : multilingualModelName)
    }

    static func modelsInstalled(in directory: URL = AppPaths.support) -> Bool {
        [norwegianModelName, multilingualModelName].allSatisfy {
            FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path)
        }
    }

    static var modelsInstalled: Bool { modelsInstalled(in: AppPaths.support) }
}
