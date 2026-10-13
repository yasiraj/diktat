import Foundation
import whisper  // framework module from whisper-b5454-xcframework (see Package.swift)

/// Local speech-to-text with whisper.cpp linked into the app. One `whisper_context` per model file, loaded on
/// first use and kept for the app's lifetime, so only the first dictation after launch (or after a language
/// change that wasn't prewarmed) pays the model load. A context isn't thread-safe; the actor runs every call.
public actor WhisperEmbeddedEngine: SpeechEngine {
    private let modelsDirectory: URL
    private let threads: Int32
    private var contexts: [URL: OpaquePointer] = [:]
    /// How many models have been loaded; tests use it to check that a loaded context is reused.
    private(set) var loadCount = 0

    init(modelsDirectory: URL = AppPaths.support,
         threads: Int32 = Int32(max(2, ProcessInfo.processInfo.activeProcessorCount - 2))) {
        self.modelsDirectory = modelsDirectory
        self.threads = threads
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
        guard !SilenceGate.isSilent(samples) else { return "" }
        let model = Transcriber.model(for: language, in: modelsDirectory)
        guard FileManager.default.fileExists(atPath: model.path) else {
            throw SpeechEngineError.modelMissing(model.lastPathComponent)
        }
        let ctx = try context(for: model)
        let rc = Self.run(ctx, samples: samples, language: language, prompt: prompt, threads: threads)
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
    private static func run(_ ctx: OpaquePointer, samples: [Float], language: String, prompt: String, threads: Int32) -> Int32 {
        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        params.n_threads = threads
        params.no_timestamps = true
        params.no_context = true
        params.suppress_blank = true
        params.print_progress = false  // the library default is true, which spams stderr
        params.print_realtime = false
        params.print_timestamps = false
        params.print_special = false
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
