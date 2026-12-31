import Foundation

/// Picks the engine by language: Parakeet for English, Whisper for Norwegian and auto-detect (Parakeet has no
/// Norwegian). While Parakeet is loading (about a minute after an app or macOS update), missing or failing,
/// English goes to Whisper, so dictation always works. Only what the current language needs stays in memory,
/// except that Parakeet is kept for a while after leaving English: macOS drops the compiled model soon after it
/// is unloaded, and compiling it again takes most of a minute.
///
/// The engine is chosen when a transcription starts and used for all of it. Whisper's model is only released
/// once nothing is using it.
actor LanguageRouter: SpeechEngine {
    private let parakeet: any LoadableEngine
    private let whisper: any SpeechEngine
    private var current: String?
    private var ready = false
    private var loading: Task<Void, Never>?
    /// Set after a failed load; cleared when the language is selected again.
    private var failed = false
    private var whisperUsers = 0
    private let keepParakeet: Duration
    /// Unloads Parakeet once `keepParakeet` has passed in another language.
    private var release: Task<Void, Never>?

    init(parakeet: any LoadableEngine, whisper: any SpeechEngine, keepParakeet: Duration = .seconds(600)) {
        self.parakeet = parakeet
        self.whisper = whisper
        self.keepParakeet = keepParakeet
    }

    var usesParakeet: Bool { ready && current == "en" }

    /// Waits for a load and a release in progress; tests use it.
    func settle() async {
        await loading?.value
        await release?.value
    }

    func transcribe(samples: [Float], language: String, prompt: String) async throws -> String {
        await select(language)
        if language == "en", ready {
            do {
                return try await parakeet.transcribe(samples: samples, language: language, prompt: prompt)
            } catch {
                Log.dictation.error("Parakeet failed, using Whisper: \(error.localizedDescription, privacy: .public)")
            }
        }
        whisperUsers += 1
        do {
            let text = try await whisper.transcribe(samples: samples, language: language, prompt: prompt)
            await finishWhisper()
            return text
        } catch {
            await finishWhisper()
            throw error
        }
    }

    func prewarm(language: String) async {
        await select(language)
        if language == "en", ready { return }
        whisperUsers += 1
        await whisper.prewarm(language: language)
        await finishWhisper()
    }

    func warmUp(language: String) async {
        await select(language)
        if language == "en", ready { return await parakeet.warmUp(language: language) }
        whisperUsers += 1
        await whisper.warmUp(language: language)
        await finishWhisper()
    }

    private func select(_ language: String) async {
        let changed = language != current
        current = language
        if changed { failed = false }
        if language == "en" {
            release?.cancel()
            release = nil
            startLoading()
        } else if ready {
            // A load still running is left alone: `loaded` does this if English isn't selected by then.
            releaseLater()
        }
        if changed { await releaseWhisper() }
    }

    private func startLoading() {
        guard !ready, loading == nil, !failed, parakeet.isInstalled else { return }
        loading = Task {
            do {
                try await parakeet.load()
                await loaded(error: nil)
            } catch {
                await loaded(error: error)
            }
        }
    }

    private func loaded(error: Error?) async {
        loading = nil
        if let error {
            Log.dictation.error("Parakeet load failed, English stays on Whisper: \(error.localizedDescription, privacy: .public)")
            failed = true
            return
        }
        ready = true
        if current != "en" { releaseLater() }
        await releaseWhisper()
    }

    private func releaseLater() {
        guard release == nil else { return }
        release = Task {
            try? await Task.sleep(for: keepParakeet)
            guard !Task.isCancelled else { return }
            await releaseParakeet()
        }
    }

    private func releaseParakeet() async {
        guard current != "en", ready else { return }
        ready = false
        release = nil
        await parakeet.unload()
    }

    private func finishWhisper() async {
        whisperUsers -= 1
        await releaseWhisper()
    }

    /// Frees every Whisper model the current language doesn't need.
    private func releaseWhisper() async {
        guard whisperUsers == 0 else { return }
        await whisper.unload(keeping: usesParakeet ? nil : current)
    }
}
