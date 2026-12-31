import Foundation
import whisper  // framework module from whisper-b5454-xcframework (see Package.swift)

/// Local speech-to-text with whisper.cpp linked into the app. One `whisper_context` per model file, loaded on
/// first use and kept until `unload`, so only the first dictation after a load pays for it. A context isn't thread-safe; the actor runs every call.
public actor WhisperEmbeddedEngine: SpeechEngine {
    private let modelsDirectory: URL
    private let threads: Int32
    private let gate: Float
    private var contexts: [URL: OpaquePointer] = [:]
    /// How many models have been loaded; tests use it to check that a loaded context is reused.
    private(set) var loadCount = 0
    /// How many warm-up passes have run; tests use it to check that a warm model is left alone.
    private(set) var warmUpCount = 0
    /// ggml's Metal backend keeps the model's memory resident for 180 s after the last computation; after that
    /// macOS may compress or swap it. Warm-up is skipped well inside that, so the memory is still resident when
    /// a recording that starts now ends a minute or so later.
    static let staysWarm: Duration = .seconds(90)
    private var lastRun: [URL: ContinuousClock.Instant] = [:]
    private let now: @Sendable () -> ContinuousClock.Instant

    init(modelsDirectory: URL = AppPaths.support,
         threads: Int32 = Int32(max(2, ProcessInfo.processInfo.activeProcessorCount - 2)),
         now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now },
         gate: Float = SilenceGate.threshold) {
        self.gate = gate
        self.modelsDirectory = modelsDirectory
        self.threads = threads
        self.now = now
        _ = Self.routeLibraryLogs
    }

    /// whisper.cpp and ggml print ~90 lines to stderr per model load (and a harmless Core ML miss);
    /// send them to the debug log instead. Set once, process-wide.
    private static let routeLibraryLogs: Void = {
        let callback: ggml_log_callback = { _, text, _ in
            guard let text else { return }
            Log.dictation.debug("\(String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines), privacy: .public)")
        }
        whisper_log_set(callback, nil)
        ggml_log_set(callback, nil)
    }()

    deinit {
        for ctx in contexts.values { whisper_free(ctx) }
    }

    /// The app's engine with a chosen thread count, for the benchmark.
    public init(threads: Int) {
        self.init(modelsDirectory: AppPaths.support, threads: Int32(threads))
    }

    public func transcribe(samples: [Float], language: String, prompt: String) async throws -> String {
        guard !SilenceGate.isSilent(samples, threshold: gate) else { return "" }
        let model = Transcriber.model(for: language, in: modelsDirectory)
        guard FileManager.default.fileExists(atPath: model.path) else {
            throw SpeechEngineError.modelMissing(model.lastPathComponent)
        }
        let ctx = try context(for: model)
        let rc = Self.run(ctx, samples: samples, language: language, prompt: prompt, threads: threads)
        lastRun[model] = now()
        guard rc == 0 else { throw SpeechEngineError.inferenceFailed(rc) }
        // Same text as the CLI engine's stdout (one line per segment), so WhisperOutput.clean filters it identically.
        let lines = (0..<whisper_full_n_segments(ctx)).map { String(cString: whisper_full_get_segment_text(ctx, $0)) }
        return WhisperOutput.clean(lines.joined(separator: "\n"))
    }

    /// Loads the model for `language` now, so the next dictation doesn't wait for it. A failure is logged here
    /// and reported again when dictation actually needs the model.
    public func prewarm(language: String) async {
        let model = Transcriber.model(for: language, in: modelsDirectory)
        guard FileManager.default.fileExists(atPath: model.path) else { return }
        do {
            _ = try context(for: model)
        } catch {
            Log.dictation.error("prewarm failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Runs a throwaway pass over silence if the model has been idle: it reads every weight, which pages the
    /// model back in, and restarts Metal's residency timer. The actor runs it before any transcription that
    /// arrives meanwhile, which then finds the model ready.
    public func warmUp(language: String) async {
        let model = Transcriber.model(for: language, in: modelsDirectory)
        if let last = lastRun[model], last.duration(to: now()) < Self.staysWarm { return }
        await prewarm(language: language)
        guard let ctx = contexts[model] else { return }
        let started = ContinuousClock.now
        let silence = [Float](repeating: 0, count: 17_600)  // whisper skips anything under 1 s
        let rc = Self.run(ctx, samples: silence, language: language == "auto" ? "en" : language, prompt: "",
                          threads: threads, warmUp: true)
        guard rc == 0 else { return }
        lastRun[model] = now()
        warmUpCount += 1
        Log.dictation.notice("warmed up in \(String(describing: ContinuousClock.now - started), privacy: .public)")
    }

    /// The actor runs this between transcriptions, never during one.
    public func unload(keeping language: String?) async {
        let keep = language.map { Transcriber.model(for: $0, in: modelsDirectory) }
        for (model, context) in contexts where model != keep {
            whisper_free(context)
            contexts[model] = nil
            lastRun[model] = nil
            Log.dictation.notice("unloaded model \(model.lastPathComponent, privacy: .public)")
        }
    }

    /// The models in memory, for tests.
    var loadedModels: [String] { contexts.keys.map(\.lastPathComponent).sorted() }

    /// The context for one model file, loaded on first use.
    private func context(for model: URL) throws -> OpaquePointer {
        if let ctx = contexts[model] { return ctx }
        var params = whisper_context_default_params()
        params.use_gpu = true
        params.flash_attn = true
        guard let ctx = whisper_init_from_file_with_params(model.path, params) else {
            throw SpeechEngineError.modelLoadFailed(model.lastPathComponent)
        }
        contexts[model] = ctx
        loadCount += 1
        Log.dictation.notice("loaded model \(model.lastPathComponent, privacy: .public)")
        return ctx
    }

    /// Greedy decoding with the same output settings as the CLI's `-nt -np`, and no state carried between calls.
    private static func run(_ ctx: OpaquePointer, samples: [Float], language: String, prompt: String, threads: Int32,
                            warmUp: Bool = false) -> Int32 {
        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        params.n_threads = threads
        params.no_timestamps = true
        params.no_context = true
        params.suppress_blank = true
        params.print_progress = false  // the library default is true, which spams stderr
        params.print_realtime = false
        params.print_timestamps = false
        params.print_special = false
        if warmUp {
            // As little computing as possible while still reading all the weights: a short audio window, one
            // token, and no retries at higher temperatures.
            params.audio_ctx = 256
            params.max_tokens = 1
            params.single_segment = true
            params.temperature_inc = 0
        }
        // The C strings must outlive whisper_full; the nested scopes guarantee that.
        return withOptionalCString(language) { lang in
            withOptionalCString(prompt.isEmpty ? nil : prompt) { initial in
                params.language = lang
                params.initial_prompt = initial
                return whisper_full(ctx, params, samples, Int32(samples.count))
            }
        }
    }
}

private func withOptionalCString<R>(_ s: String?, _ body: (UnsafePointer<CChar>?) -> R) -> R {
    if let s { return s.withCString { body($0) } }
    return body(nil)
}
