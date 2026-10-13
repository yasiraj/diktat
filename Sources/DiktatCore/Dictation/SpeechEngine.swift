import Foundation

/// Turns recorded audio into raw text. The app talks to this and never to a concrete engine, so the engine
/// can change (in-process whisper.cpp now, the whisper-cli subprocess as a fallback) without touching the app.
protocol SpeechEngine: Sendable {
    /// `samples` are 16 kHz mono floats; `language` is "en", "no" or "auto"; `prompt` biases spelling
    /// (personal dictionary + text near the cursor). Returns trimmed text, "" for silence or noise.
    func transcribe(samples: [Float], language: String, prompt: String) async throws -> String
    /// Gets whatever `language` needs ready (e.g. loads its model) before the first dictation.
    func prewarm(language: String) async
}

enum SpeechEngines {
    /// The one place the app chooses its engine: whisper.cpp in-process. If that engine's model won't load,
    /// dictation falls back to whisper-cli, but only when it is installed; it isn't required.
    static func makeDefault() -> any SpeechEngine {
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
