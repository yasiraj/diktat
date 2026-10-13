import Foundation

/// Local speech-to-text via whisper.cpp's `whisper-cli` and NbAiLab's Norwegian/English Whisper model.
enum Transcriber {
    /// NbAiLab's model is far better at Norwegian but always assumes Norwegian (and translates English),
    /// so it's only used when the user picks Norsk. English and auto-detect use OpenAI's multilingual model.
    static let norwegianModel = AppPaths.support.appendingPathComponent("ggml-nb-whisper-small-q5_0.bin")
    static let multilingualModel = AppPaths.support.appendingPathComponent("ggml-small-q5_1.bin")
    static func model(for language: String) -> URL { language == "no" ? norwegianModel : multilingualModel }
    static var modelsInstalled: Bool {
        [norwegianModel, multilingualModel].allSatisfy { FileManager.default.fileExists(atPath: $0.path) }
    }

    static var cliPath: String? {
        ["/opt/homebrew/bin/whisper-cli", "/usr/local/bin/whisper-cli"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Whisper's well-known hallucinations on silence/noise (Norwegian TV subtitles, YouTube outros).
    private static let hallucinations = [
        "teksting av", "undertekster", "tekst:", "takk for at du så", "takk for meg",
        "thanks for watching", "thank you for watching", "subtitles by",
    ]

    static func transcribe(samples: [Float], language: String, prompt: String) async throws -> String {
        guard let cli = cliPath else { throw err("whisper-cli not found. Run: brew install whisper-cpp") }
        let modelURL = model(for: language)
        guard FileManager.default.fileExists(atPath: modelURL.path) else { throw err("Speech model missing: \(modelURL.lastPathComponent). See README.") }

        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("diktat-\(UUID().uuidString).wav")
        try Recorder.writeWAV(samples, to: wav)
        defer { try? FileManager.default.removeItem(at: wav) }

        var args = ["-m", modelURL.path, "-f", wav.path, "-l", language, "-nt", "-np",
                    "-t", "\(max(2, ProcessInfo.processInfo.activeProcessorCount - 2))"]
        if !prompt.isEmpty { args += ["--prompt", prompt] }

        let out = try await run(cli, args)
        var text = out
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !($0.hasPrefix("[") && $0.hasSuffix("]")) && !($0.hasPrefix("(") && $0.hasSuffix(")")) }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        if hallucinations.contains(where: { lower.hasPrefix($0) }) { text = "" }
        return text
    }

    private static func run(_ exe: String, _ args: [String]) async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: exe)
            p.arguments = args
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            p.terminationHandler = { proc in
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                if proc.terminationStatus == 0 {
                    cont.resume(returning: String(decoding: data, as: UTF8.self))
                } else {
                    cont.resume(throwing: err("whisper-cli exited with \(proc.terminationStatus)"))
                }
            }
            do { try p.run() } catch { cont.resume(throwing: error) }
        }
    }

    private static func err(_ msg: String) -> NSError {
        NSError(domain: "Diktat", code: 2, userInfo: [NSLocalizedDescriptionKey: msg])
    }
}
