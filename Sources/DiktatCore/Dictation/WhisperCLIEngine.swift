import Foundation

/// Local speech-to-text via whisper.cpp's `whisper-cli` subprocess.
public struct WhisperCLIEngine: SpeechEngine {
    var cliPath: String?
    var modelsDirectory: URL
    var tempDirectory: URL
    var threads: Int

    /// Leaves two cores free for the rest of the Mac.
    public static var defaultThreads: Int { max(2, ProcessInfo.processInfo.activeProcessorCount - 2) }

    init(cliPath: String? = WhisperCLIEngine.locateCLI(),
         modelsDirectory: URL = AppPaths.support,
         tempDirectory: URL = FileManager.default.temporaryDirectory,
         threads: Int = WhisperCLIEngine.defaultThreads) {
        self.cliPath = cliPath
        self.modelsDirectory = modelsDirectory
        self.tempDirectory = tempDirectory
        self.threads = threads
    }

    /// The app's engine with a chosen thread count, for the benchmark.
    public init(threads: Int) {
        self.init(cliPath: Self.locateCLI(), modelsDirectory: AppPaths.support,
                  tempDirectory: FileManager.default.temporaryDirectory, threads: threads)
    }

    static func locateCLI() -> String? {
        ["/opt/homebrew/bin/whisper-cli", "/usr/local/bin/whisper-cli"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Nothing to load: each run starts a process.
    public func prewarm(language: String) async {}

    public func transcribe(samples: [Float], language: String, prompt: String) async throws -> String {
        guard let cli = cliPath else { throw SpeechEngineError.cliNotFound }
        let modelURL = Transcriber.model(for: language, in: modelsDirectory)
        guard FileManager.default.fileExists(atPath: modelURL.path) else {
            throw SpeechEngineError.modelMissing(modelURL.lastPathComponent)
        }
        guard !SilenceGate.isSilent(samples) else { return "" }

        let wav = tempDirectory.appendingPathComponent("\(Self.tempPrefix)\(UUID().uuidString).wav")
        // Registered before the write so a half-written file is removed too, whatever happens next.
        defer { try? FileManager.default.removeItem(at: wav) }
        try Recorder.writeWAV(samples, to: wav)

        let args = Self.arguments(model: modelURL, wav: wav, language: language, prompt: prompt, threads: threads)
        return WhisperOutput.clean(try await Self.run(cli, args))
    }

    static func arguments(model: URL, wav: URL, language: String, prompt: String, threads: Int) -> [String] {
        var args = ["-m", model.path, "-f", wav.path, "-l", language, "-nt", "-np", "-t", "\(threads)"]
        if !prompt.isEmpty { args += ["--prompt", prompt] }
        return args
    }

    // MARK: Temp files

    static let tempPrefix = "diktat-"

    /// Removes WAVs left behind by a crash or kill mid-transcription.
    static func removeStaleTempFiles(in directory: URL = FileManager.default.temporaryDirectory,
                                     olderThan age: TimeInterval = 3600, now: Date = Date()) {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for url in files where url.lastPathComponent.hasPrefix(tempPrefix) && url.pathExtension == "wav" {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, now.timeIntervalSince(modified) > age { try? FileManager.default.removeItem(at: url) }
        }
    }

    // MARK: Process

    /// Reads stdout while the process runs: waiting for exit first could deadlock once the pipe buffer fills.
    private static func run(_ exe: String, _ args: [String]) async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: exe)
                p.arguments = args
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = FileHandle.nullDevice
                do { try p.run() } catch { cont.resume(throwing: error); return }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if p.terminationStatus == 0 {
                    cont.resume(returning: String(decoding: data, as: UTF8.self))
                } else {
                    cont.resume(throwing: SpeechEngineError.processFailed(p.terminationStatus))
                }
            }
        }
    }
}
