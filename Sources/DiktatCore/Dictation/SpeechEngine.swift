import Foundation

/// Turns recorded audio into raw text. The app talks to this and never to a concrete engine, so another
/// engine (e.g. whisper.cpp embedded in-process) can replace the subprocess one in `SpeechEngines`.
public protocol SpeechEngine: Sendable {
    /// `samples` are 16 kHz mono floats; `language` is "en", "no" or "auto"; `prompt` biases spelling
    /// (personal dictionary + text near the cursor). Returns trimmed text, "" for silence or noise.
    func transcribe(samples: [Float], language: String, prompt: String) async throws -> String
}

enum SpeechEngines {
    /// The one place the app chooses its engine.
    static func makeDefault() -> any SpeechEngine { WhisperCLIEngine() }
}

enum SpeechEngineError: LocalizedError, Equatable {
    case cliNotFound
    case modelMissing(String)
    case processFailed(Int32)

    var errorDescription: String? {
        switch self {
        case .cliNotFound: "whisper-cli not found. Run: brew install whisper-cpp"
        case .modelMissing(let name): "Speech model missing: \(name). See README."
        case .processFailed(let status): "whisper-cli exited with \(status)"
        }
    }
}

/// Near-silence is never sent to a model: Whisper writes words for it ("you", "kanskje", "bitter").
/// Every engine can check this before transcribing.
enum SilenceGate {
    /// RMS of 16 kHz mono samples (full scale is 1). Speech in the benchmark corpus is at least 0.086; digital
    /// silence and hum are at most 0.009. 0.02 (about -34 dBFS) is far below speech. A missed quiet word costs
    /// more than a hallucinated one, so the threshold is not raised to 0.03, which would also catch the louder
    /// noise clip (0.027) that still gets through.
    static let threshold: Float = 0.02

    static func isSilent(_ samples: [Float]) -> Bool {
        Recorder.rms(samples) < threshold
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
