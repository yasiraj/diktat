import Testing
@testable import DiktatCore

/// The real models live in Diktat's support folder after the README's setup. CI has none, so the tests that need
/// them are skipped there. They only read the models; nothing is written to the folder.
private let multilingualInstalled = FileManager.default.fileExists(atPath: Transcriber.model(for: "en").path)
private let norwegianInstalled = FileManager.default.fileExists(atPath: Transcriber.model(for: "no").path)

/// Synthesizes `text` with the system voice as 16 kHz mono samples.
private func speech(_ text: String, in dir: URL) throws -> [Float] {
    let wav = dir.appendingPathComponent("speech.wav")
    let say = Process()
    say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    say.arguments = ["-o", wav.path, "--data-format=LEI16@16000", text]
    try say.run()
    say.waitUntilExit()
    return try readWAVSamples(wav)
}

@Suite struct WhisperEmbeddedEngineTests {
    @Test func missingModelThrowsBeforeLoading() async throws {
        try await withTempDir { tmp in
            let engine = WhisperEmbeddedEngine(modelsDirectory: tmp, threads: 2)
            await #expect(throws: SpeechEngineError.modelMissing(Transcriber.multilingualModelName)) {
                _ = try await engine.transcribe(samples: [0.1], language: "en", prompt: "")
            }
            let loads = await engine.loadCount
            #expect(loads == 0)
        }
    }

    @Test func unreadableModelThrowsLoadFailed() async throws {
        try await withTempDir { tmp in
            try Data("not a whisper model".utf8).write(to: tmp.appendingPathComponent(Transcriber.multilingualModelName))
            let engine = WhisperEmbeddedEngine(modelsDirectory: tmp, threads: 2)
            await #expect(throws: SpeechEngineError.modelLoadFailed(Transcriber.multilingualModelName)) {
                _ = try await engine.transcribe(samples: [0.1], language: "en", prompt: "")
            }
        }
    }

    @Test(.enabled(if: multilingualInstalled))
    func transcribesSynthesizedSpeech() async throws {
        try await withTempDir { tmp in
            let samples = try speech("Hello, this is a test of the dictation app.", in: tmp)
            let engine = WhisperEmbeddedEngine(modelsDirectory: AppPaths.support, threads: 2)
            let text = try await engine.transcribe(samples: samples, language: "en", prompt: "")
            #expect(text.lowercased().contains("dictation"))
            #expect(!text.contains("\n"))
        }
    }

    @Test(.enabled(if: multilingualInstalled))
    func secondCallReusesTheLoadedContext() async throws {
        try await withTempDir { tmp in
            let samples = try speech("Hello, this is a test of the dictation app.", in: tmp)
            let engine = WhisperEmbeddedEngine(modelsDirectory: AppPaths.support, threads: 2)
            _ = try await engine.transcribe(samples: samples, language: "en", prompt: "")
            _ = try await engine.transcribe(samples: samples, language: "en", prompt: "Diktat")
            let loads = await engine.loadCount
            #expect(loads == 1)
        }
    }

    @Test(.enabled(if: multilingualInstalled))
    func prewarmLoadsOnceAndDictationReusesIt() async throws {
        try await withTempDir { tmp in
            let samples = try speech("Hello, this is a test of the dictation app.", in: tmp)
            let engine = WhisperEmbeddedEngine(modelsDirectory: AppPaths.support, threads: 2)
            await engine.prewarm(language: "en")
            let afterPrewarm = await engine.loadCount
            #expect(afterPrewarm == 1)
            await engine.prewarm(language: "en")
            _ = try await engine.transcribe(samples: samples, language: "en", prompt: "")
            let loads = await engine.loadCount
            #expect(loads == 1)
        }
    }

    @Test(.enabled(if: multilingualInstalled))
    func warmUpRunsOnlyWhenTheModelHasBeenIdle() async throws {
        try await withTempDir { tmp in
            let samples = try speech("Hello, this is a test of the dictation app.", in: tmp)
            let time = TestClock()
            let engine = WhisperEmbeddedEngine(modelsDirectory: AppPaths.support, threads: 2, now: { time.now })
            await engine.warmUp(language: "en")          // loads, then runs the pass
            await engine.warmUp(language: "en")          // just used
            var passes = await engine.warmUpCount
            #expect(passes == 1)
            time.advance(.seconds(91))
            _ = try await engine.transcribe(samples: samples, language: "en", prompt: "")
            await engine.warmUp(language: "en")          // a dictation counts as use
            passes = await engine.warmUpCount
            #expect(passes == 1)
            time.advance(.seconds(91))
            await engine.warmUp(language: "en")
            passes = await engine.warmUpCount
            #expect(passes == 2)
            // The throwaway pass leaves nothing behind.
            let text = try await engine.transcribe(samples: samples, language: "en", prompt: "")
            #expect(text.lowercased().contains("dictation"))
            let loads = await engine.loadCount
            #expect(loads == 1)
        }
    }

    @Test(.enabled(if: multilingualInstalled && norwegianInstalled))
    func unloadKeepsOnlyWhatTheLanguageNeeds() async {
        let engine = WhisperEmbeddedEngine(modelsDirectory: AppPaths.support, threads: 2)
        await engine.prewarm(language: "en")
        await engine.prewarm(language: "no")
        await engine.unload(keeping: "no")
        #expect(await engine.loadedModels == [Transcriber.norwegianModelName])
        await engine.unload(keeping: nil)
        #expect(await engine.loadedModels.isEmpty)
    }

    @Test func warmUpWithoutAModelDoesNothing() async throws {
        try await withTempDir { tmp in
            let engine = WhisperEmbeddedEngine(modelsDirectory: tmp, threads: 2)
            await engine.warmUp(language: "en")
            let passes = await engine.warmUpCount
            #expect(passes == 0)
        }
    }

    @Test(.enabled(if: multilingualInstalled && norwegianInstalled))
    func norwegianAndMultilingualModelsAreCachedSeparately() async throws {
        try await withTempDir { tmp in
            let samples = try speech("Hello, this is a test of the dictation app.", in: tmp)
            let engine = WhisperEmbeddedEngine(modelsDirectory: AppPaths.support, threads: 2)
            _ = try await engine.transcribe(samples: samples, language: "en", prompt: "")
            _ = try await engine.transcribe(samples: samples, language: "no", prompt: "")
            _ = try await engine.transcribe(samples: samples, language: "auto", prompt: "")
            let loads = await engine.loadCount
            #expect(loads == 2)
        }
    }
}

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var instant = ContinuousClock.now
    var now: ContinuousClock.Instant { lock.withLock { instant } }
    func advance(_ duration: Duration) { lock.withLock { instant += duration } }
}

/// Stands in for a real engine so the fallback rules can be tested without a model.
private struct StubEngine: SpeechEngine {
    let output: Result<String, SpeechEngineError>
    func transcribe(samples: [Float], language: String, prompt: String) async throws -> String { try output.get() }
    func prewarm(language: String) async {}
}

@Suite struct FallbackSpeechEngineTests {
    @Test func fallsBackWhenThePrimaryModelWontLoad() async throws {
        let engine = FallbackSpeechEngine(primary: StubEngine(output: .failure(.modelLoadFailed("x.bin"))),
                                          fallback: StubEngine(output: .success("from the cli")))
        let text = try await engine.transcribe(samples: [0.1], language: "en", prompt: "")
        #expect(text == "from the cli")
    }

    @Test func missingModelIsReportedNotRetriedWithTheFallback() async throws {
        let engine = FallbackSpeechEngine(primary: StubEngine(output: .failure(.modelMissing("x.bin"))),
                                          fallback: StubEngine(output: .success("from the cli")))
        await #expect(throws: SpeechEngineError.modelMissing("x.bin")) {
            _ = try await engine.transcribe(samples: [0.1], language: "en", prompt: "")
        }
    }

    @Test func whenBothFailThePrimaryErrorIsReported() async throws {
        let engine = FallbackSpeechEngine(primary: StubEngine(output: .failure(.modelLoadFailed("x.bin"))),
                                          fallback: StubEngine(output: .failure(.processFailed(1))))
        await #expect(throws: SpeechEngineError.modelLoadFailed("x.bin")) {
            _ = try await engine.transcribe(samples: [0.1], language: "en", prompt: "")
        }
    }

    @Test func primaryResultIsUsedWhenItWorks() async throws {
        let engine = FallbackSpeechEngine(primary: StubEngine(output: .success("embedded")),
                                          fallback: StubEngine(output: .success("from the cli")))
        let text = try await engine.transcribe(samples: [0.1], language: "en", prompt: "")
        #expect(text == "embedded")
    }
}
