import FluidAudio
import Testing
@testable import DiktatCore

/// Holds a load or a transcription until the test lets it go.
private actor Door {
    private var open = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    var arrived: Bool { !waiting.isEmpty }
    func pass() async { if !open { await withCheckedContinuation { waiting.append($0) } } }
    func release() { open = true; waiting.forEach { $0.resume() }; waiting = [] }
}

private actor FakeParakeet: LoadableEngine {
    nonisolated let isInstalled: Bool
    let door = Door()
    private(set) var loads = 0, unloads = 0
    var loadError: Error?
    var transcribeError: Error?

    init(installed: Bool = true) { isInstalled = installed }
    func fail(load: Error? = nil, transcribe: Error? = nil) { loadError = load; transcribeError = transcribe }
    /// Like the real engine: a load that `unload` overtook returns normally but leaves no model.
    private(set) var hasModel = false
    func load() async throws {
        loads += 1
        let mine = unloads
        await door.pass()
        if let loadError { throw loadError }
        if unloads == mine { hasModel = true }
    }
    func unload() async { unloads += 1; hasModel = false }
    func transcribe(samples: [Float], language: String, prompt: String) async throws -> String {
        if let transcribeError { throw transcribeError }
        return "parakeet"
    }
    func prewarm(language: String) async {}
}

private actor FakeWhisper: SpeechEngine {
    private(set) var kept: [String?] = []
    private(set) var door: Door?
    func hold(_ new: Door) { door = new }
    func transcribe(samples: [Float], language: String, prompt: String) async throws -> String {
        await door?.pass()
        return "whisper \(language)"
    }
    func prewarm(language: String) async {}
    func unload(keeping language: String?) async { kept.append(language) }
}

private func say(_ router: LanguageRouter, _ language: String) async throws -> String {
    try await router.transcribe(samples: [0.1], language: language, prompt: "")
}

@Suite struct LanguageRouterTests {
    @Test func englishUsesWhisperWhileParakeetLoadsThenReleasesIt() async throws {
        let parakeet = FakeParakeet(), whisper = FakeWhisper()
        let router = LanguageRouter(parakeet: parakeet, whisper: whisper)
        #expect(try await say(router, "en") == "whisper en")
        #expect(await whisper.kept.allSatisfy { $0 == "en" })
        await parakeet.door.release()
        await router.settle()
        #expect(try await say(router, "en") == "parakeet")
        #expect(await whisper.kept.last == .some(nil))  // nothing kept
        #expect(await parakeet.loads == 1)
    }

    @Test func aMissingModelNeverLoadsAndEnglishStillWorks() async throws {
        let parakeet = FakeParakeet(installed: false)
        let router = LanguageRouter(parakeet: parakeet, whisper: FakeWhisper())
        #expect(try await say(router, "en") == "whisper en")
        #expect(await parakeet.loads == 0)
    }

    @Test func aFailedLoadIsNotRetriedOnEveryDictation() async throws {
        let parakeet = FakeParakeet()
        await parakeet.fail(load: Boom())
        await parakeet.door.release()
        let router = LanguageRouter(parakeet: parakeet, whisper: FakeWhisper())
        for _ in 0..<3 {
            #expect(try await say(router, "en") == "whisper en")
            await router.settle()
        }
        #expect(await parakeet.loads == 1)
        _ = try await say(router, "no")
        await parakeet.fail()
        await router.prewarm(language: "en")  // choosing English again tries once more
        await router.settle()
        #expect(try await say(router, "en") == "parakeet")
    }

    @Test func aParakeetErrorFallsBackForThatDictationAndReleasesWhisperAfter() async throws {
        let parakeet = FakeParakeet(), whisper = FakeWhisper()
        await parakeet.door.release()
        await parakeet.fail(transcribe: Boom())
        let router = LanguageRouter(parakeet: parakeet, whisper: whisper)
        await router.prewarm(language: "en")
        await router.settle()
        #expect(try await say(router, "en") == "whisper en")
        #expect(await whisper.kept.last == .some(nil))
    }

    @Test(arguments: ["no", "auto"])
    func otherLanguagesUseWhisperAndUnloadParakeet(_ language: String) async throws {
        let parakeet = FakeParakeet(), whisper = FakeWhisper()
        await parakeet.door.release()
        let router = LanguageRouter(parakeet: parakeet, whisper: whisper, keepParakeet: .zero)
        await router.prewarm(language: "en")
        await router.settle()
        #expect(try await say(router, language) == "whisper \(language)")
        await router.settle()
        #expect(await parakeet.unloads == 1)
        #expect(await whisper.kept.last == language)
    }

    @Test func whisperIsNotReleasedDuringADictationThatUsesIt() async throws {
        let parakeet = FakeParakeet(), whisper = FakeWhisper(), slow = Door()
        await whisper.hold(slow)
        let router = LanguageRouter(parakeet: parakeet, whisper: whisper)
        let dictation = Task { try await say(router, "en") }
        while await !slow.arrived { await Task.yield() }
        await parakeet.door.release()  // Parakeet becomes ready mid-dictation
        await router.settle()
        #expect(await !whisper.kept.contains { $0 == nil })
        await slow.release()
        #expect(try await dictation.value == "whisper en")  // the same engine to the end
        #expect(await whisper.kept.last == .some(nil))
    }

    @Test func aLoadThatFinishesAfterSwitchingToNorwegianIsThrownAway() async throws {
        let parakeet = FakeParakeet()
        let router = LanguageRouter(parakeet: parakeet, whisper: FakeWhisper(), keepParakeet: .zero)
        await router.prewarm(language: "en")
        while await !parakeet.door.arrived { await Task.yield() }
        await router.prewarm(language: "no")
        await parakeet.door.release()
        await router.settle()
        #expect(await !router.usesParakeet)
        #expect(await parakeet.unloads >= 1)
    }

    @Test func aShortVisitToNorwegianKeepsTheModel() async throws {
        let parakeet = FakeParakeet()
        await parakeet.door.release()
        let router = LanguageRouter(parakeet: parakeet, whisper: FakeWhisper())
        await router.prewarm(language: "en")
        await router.settle()
        #expect(try await say(router, "no") == "whisper no")
        #expect(try await say(router, "en") == "parakeet")
        #expect(await parakeet.loads == 1)
        #expect(await parakeet.unloads == 0)
    }

    @Test func switchingAwayAndBackWhileLoadingKeepsTheModel() async throws {
        let parakeet = FakeParakeet()
        let router = LanguageRouter(parakeet: parakeet, whisper: FakeWhisper())
        await router.prewarm(language: "en")
        while await !parakeet.door.arrived { await Task.yield() }
        await router.prewarm(language: "no")
        await router.prewarm(language: "en")
        await parakeet.door.release()
        await router.settle()
        #expect(await router.usesParakeet)
        #expect(await parakeet.hasModel)
        #expect(await parakeet.loads == 1)
    }
}

/// Set to a folder holding the Parakeet model to run the tests that need it; defaults to the installed one.
private let parakeetFolder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["DIKTAT_PARAKEET_DIR"]
    ?? AppPaths.support.appendingPathComponent(ParakeetEngine.folderName).path)

@Suite struct ParakeetEngineTests {
    @Test func aMissingModelFailsWithoutTheNetwork() async throws {
        try await withTempDir { tmp in
            let engine = ParakeetEngine(directory: tmp)
            #expect(ModelHub.offlineMode)
            #expect(!engine.isInstalled)
            await #expect(throws: SpeechEngineError.modelMissing(ParakeetEngine.folderName)) {
                _ = try await engine.transcribe(samples: [Float](repeating: 0.1, count: 16_000), language: "en", prompt: "")
            }
            #expect(fileCount(in: tmp) == 0)  // nothing was downloaded
        }
    }

    @Test func silenceReturnsNothingWithoutLoadingAModel() async throws {
        try await withTempDir { tmp in
            let engine = ParakeetEngine(directory: tmp)
            let text = try await engine.transcribe(samples: [Float](repeating: 0, count: 16_000), language: "en", prompt: "")
            #expect(text == "")
        }
    }

    @Test(.enabled(if: ParakeetEngine(directory: parakeetFolder).isInstalled))
    func clipsUnderTheLibraryMinimumArePaddedNotRefused() async throws {
        let engine = ParakeetEngine(directory: parakeetFolder)
        for count in [800, 3_200, 4_799] {
            let tone = (0..<count).map { 0.1 * sin(Float($0) * 0.09) }
            _ = try await engine.transcribe(samples: tone, language: "en", prompt: "")  // no throw
        }
    }
}
