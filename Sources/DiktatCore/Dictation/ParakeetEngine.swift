import CoreML
import FluidAudio
import Foundation

/// An engine whose model is slow to load (compiled for the Neural Engine) and can be let go again.
protocol LoadableEngine: SpeechEngine {
    var isInstalled: Bool { get }
    /// Ready to transcribe once this returns.
    func load() async throws
    func unload() async
}

/// English speech-to-text with Parakeet Ultra on the Neural Engine, through FluidAudio.
///
/// Models are read from a local folder and nothing else: `AsrModels.loadLocal` opens files, and FluidAudio's
/// offline mode makes every download path in the library throw. The library's custom vocabulary and CTC
/// boosting are left off (they invent names); `VocabularyCorrector` handles those afterwards.
public actor ParakeetEngine: LoadableEngine {
    static let folderName = "parakeet-ultra"
    static let files = ["Preprocessor.mlmodelc", "Encoder.mlmodelc", "Decoder.mlmodelc", "JointDecisionv3.mlmodelc",
                        "parakeet_vocab.json"]
    /// Core ML models idle this long get a throwaway pass while the user is still talking.
    static let staysWarm: Duration = .seconds(90)
    /// The library rejects anything under 0.3 s; shorter takes are padded with silence.
    private static let paddedLength = 16_000

    private let directory: URL
    private let gate: Float
    private var manager: AsrManager?
    private var loading: Task<AsrManager, Error>?
    /// Bumped by `unload`, so a load that finishes afterwards is thrown away.
    private var generation = 0
    private var lastRun = ContinuousClock.now

    public init() {
        self.init(directory: AppPaths.support.appendingPathComponent(Self.folderName))
    }

    /// A model folder other than the app's, for the benchmark.
    public init(folder: URL) {
        self.init(directory: folder)
    }

    init(directory: URL, gate: Float = SilenceGate.parakeetThreshold) {
        self.directory = directory
        self.gate = gate
        ModelHub.offlineMode = true
    }

    nonisolated var isInstalled: Bool {
        Self.files.allSatisfy { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }
    }

    func load() async throws {
        if manager != nil { return }
        let mine = generation
        let task = loading ?? Task { try await Self.open(directory, installed: isInstalled) }
        loading = task
        do {
            let loaded = try await task.value
            if generation == mine { manager = loaded; loading = nil; lastRun = .now }
        } catch {
            if generation == mine { loading = nil }
            throw error
        }
    }

    func unload() async {
        generation += 1
        manager = nil  // a transcription in flight holds its own reference
        loading = nil
    }

    private static func open(_ directory: URL, installed: Bool) async throws -> AsrManager {
        guard installed else { throw SpeechEngineError.modelMissing(folderName) }
        let started = ContinuousClock.now
        // Compiling takes about a minute the first time, so it runs on a thread of its own.
        let models: AsrModels = try await withCheckedThrowingContinuation { done in
            DispatchQueue.global(qos: .utility).async {
                done.resume(with: Result { try AsrModels.loadLocal(from: directory, version: .ultra) })
            }
        }
        let manager = AsrManager(config: .default, models: models)
        // The first pass is slower than the rest; do it before anything is waiting.
        _ = try await run(manager, [Float](repeating: 0, count: paddedLength))
        Log.dictation.notice("loaded Parakeet in \(String(describing: ContinuousClock.now - started), privacy: .public)")
        return manager
    }

    private static func run(_ manager: AsrManager, _ samples: [Float]) async throws -> String {
        // New for every dictation: nothing carries over from the last one.
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        return try await manager.transcribe(samples, decoderState: &state).text
    }

    public func transcribe(samples: [Float], language: String, prompt: String) async throws -> String {
        guard !SilenceGate.isSilent(samples, threshold: gate) else { return "" }
        try await load()
        guard let manager else { throw SpeechEngineError.modelLoadFailed(Self.folderName) }
        var audio = samples
        if audio.count < Self.paddedLength { audio += [Float](repeating: 0, count: Self.paddedLength - audio.count) }
        let text = try await Self.run(manager, audio).trimmingCharacters(in: .whitespacesAndNewlines)
        lastRun = .now
        return text.contains(where: { $0.isLetter || $0.isNumber }) ? text : ""
    }

    public func prewarm(language: String) async {
        do { try await load() } catch {
            Log.dictation.error("Parakeet load failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    public func warmUp(language: String) async {
        guard let manager else { return await prewarm(language: language) }
        guard lastRun.duration(to: .now) >= Self.staysWarm else { return }
        lastRun = .now
        _ = try? await Self.run(manager, [Float](repeating: 0, count: Self.paddedLength))
    }
}
