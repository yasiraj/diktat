import Testing
@testable import DiktatCore

final class FakeRecorder: AudioRecording {
    var onLevel: ((Float) -> Void)?
    var samples: [Float] = Array(repeating: 0.1, count: 16_000)
    var startError: Error?
    private(set) var starts = 0, stops = 0

    func startAsync(_ completion: @escaping (Error?) -> Void) { starts += 1; completion(startError) }
    func stop() -> [Float] { stops += 1; return samples }
}

final class FakeEngine: SpeechEngine, @unchecked Sendable {
    var result: Result<String, Error> = .success("hello world")
    private(set) var calls: [(samples: Int, language: String, prompt: String)] = []
    func transcribe(samples: [Float], language: String, prompt: String) async throws -> String {
        calls.append((samples.count, language, prompt))
        return try result.get()
    }
    func prewarm(language: String) async {}
    private(set) var warmUps: [String] = []
    private let warmLock = NSLock()
    var warmUpCalls: [String] { warmLock.withLock { warmUps } }
    func warmUp(language: String) async { warmLock.withLock { warmUps.append(language) } }
}

final class FakeContext: ContextProviding {
    var queue: [ScreenContext] = []
    var fallback = ScreenContext()
    func capture() -> ScreenContext { queue.isEmpty ? fallback : queue.removeFirst() }
}

@MainActor
final class FakeInserter: TextInserting {
    var canInsert = true
    private(set) var inserted: [String] = []
    private(set) var copied: [String] = []
    func insert(_ text: String) { inserted.append(text) }
    func copyToClipboard(_ text: String) { copied.append(text) }
}

struct Boom: LocalizedError { var errorDescription: String? { "boom" } }

@MainActor
final class Session {
    let recorder = FakeRecorder(), engine = FakeEngine(), context = FakeContext(), inserter = FakeInserter()
    var settings = DictationSettings(language: "en", aiCleanup: false, vocabulary: ["Diktat", "Velga"])
    var clock = Date(timeIntervalSince1970: 1_000)
    var aiCalls: [String] = []
    var aiResult = "AI cleaned"
    private(set) var events: [DictationEvent] = []
    private(set) var history: [HistoryRecord] = []
    private var timers: [@MainActor () -> Void] = []
    let controller: DictationController

    init() {
        var me: Session?
        var deps = DictationDependencies(
            recorder: recorder, engine: engine, context: context, inserter: inserter,
            saveHistory: { r in MainActor.assumeIsolated { me?.history.append(r) } },
            settings: { MainActor.assumeIsolated { me?.settings ?? DictationSettings(language: "en", aiCleanup: false, vocabulary: []) } })
        deps.now = { MainActor.assumeIsolated { me?.clock ?? Date() } }
        deps.aiClean = { text, _ in
            await MainActor.run { me?.aiCalls.append(text); return me?.aiResult ?? text }
        }
        deps.schedule = { _, work in MainActor.assumeIsolated { me?.timers.append(work) } }
        controller = DictationController(deps)
        me = self
        controller.onEvent = { [unowned self] in events.append($0) }
    }

    /// Press, hold for `seconds`, release, and wait for the pipeline.
    func dictate(holding seconds: TimeInterval = 1.0) async {
        controller.begin()
        controller.showListening()
        clock.addTimeInterval(seconds)
        controller.stop()
        await controller.pipeline?.value
    }

    func fireTimers() { let t = timers; timers = []; t.forEach { $0() } }
    var states: [DictationState] { events.compactMap { if case .state(let s) = $0 { s } else { nil } } }
    var notices: [String] { events.compactMap { if case .notice(let m) = $0 { m } else { nil } } }
    func has(_ e: DictationEvent) -> Bool { events.contains(e) }
}

@MainActor @Suite struct DictationControllerTests {
    @Test func happyPathRunsRecordTranscribeCleanInsert() async {
        let s = Session()
        s.engine.result = .success("um hello world")
        s.context.fallback.before = "Hei."
        s.context.fallback.bundleID = "com.example.app"
        await s.dictate()

        #expect(s.states == [.listening, .processing, .inserted])
        #expect(s.inserter.inserted == [" Hello world"])  // fillers gone, capitalised, space after "Hei."
        #expect(s.inserter.copied.isEmpty)
        #expect(s.events.last == .finished)
        #expect(s.has(.historyChanged))
        #expect(s.history.count == 1)
        #expect(s.history[0].raw == "um hello world")
        #expect(s.history[0].cleaned == "Hello world")
        #expect(s.history[0].app == "com.example.app")
        #expect(s.history[0].lang == "en")
        #expect(s.history[0].audioSec == 1.0)
        #expect(s.engine.calls.count == 1)
        #expect(s.engine.calls[0].language == "en")
    }

    @Test func barReturnsToIdleAfterTheFlash() async {
        let s = Session()
        await s.dictate()
        #expect(s.controller.state == .inserted)
        s.fireTimers()
        #expect(s.controller.state == .idle)
    }

    @Test func aFlashDoesNotOverrideANewerState() async {
        let s = Session()
        await s.dictate()
        s.controller.begin()
        s.controller.showListening()
        s.fireTimers()  // stale flash timer of the previous dictation
        #expect(s.controller.state == .listening)
    }

    @Test func promptCarriesDictionaryAndTextBeforeTheCursor() async {
        let s = Session()
        s.context.fallback.before = "Møte med Kari"
        await s.dictate()
        #expect(s.engine.calls[0].prompt == "Diktat, Velga. Møte med Kari")
    }

    @Test(arguments: [
        (["Diktat", "Velga"], "Hello there", "Diktat, Velga. Hello there"),
        ([], "Hello there", "Hello there"),
        (["Diktat"], "", "Diktat"),
        ([], "", ""),
    ])
    func promptShape(_ vocab: [String], _ before: String, _ expected: String) {
        #expect(DictationController.prompt(vocabulary: vocab, before: before) == expected)
    }

    @Test func promptUsesOnlyTheLast200CharactersBefore() {
        let before = String(repeating: "a", count: 500) + "END"
        let p = DictationController.prompt(vocabulary: [], before: before)
        #expect(p.count == 200)
        #expect(p.hasSuffix("END"))
    }

    @Test func tooShortPressIsDiscardedWithoutTranscribing() async {
        let s = Session()
        await s.dictate(holding: 0.2)
        #expect(s.engine.calls.isEmpty)
        #expect(s.inserter.inserted.isEmpty)
        #expect(s.states == [.listening, .idle])
        #expect(s.events.last == .finished)
    }

    @Test func silentRecordingIsDiscarded() async {
        let s = Session()
        s.recorder.samples = Array(repeating: 0.0005, count: 16_000)
        await s.dictate()
        #expect(s.engine.calls.isEmpty)
        #expect(s.events.last == .finished)
    }

    @Test func passwordFieldAtPressRecordsNothing() {
        let s = Session()
        s.context.fallback.isSecure = true
        #expect(!s.controller.begin())
        #expect(s.recorder.starts == 0)
        #expect(s.controller.state == .failed(.secureField))
        #expect(s.has(.abortGesture))
        #expect(s.notices.isEmpty)
        s.controller.cancel()  // the machine's Esc arrives: the ✕ stays until its timer
        #expect(s.controller.state == .failed(.secureField))
        s.fireTimers()
        #expect(s.controller.state == .idle)
    }

    @Test func passwordFieldAtStopNeverGetsTheText() async {
        let s = Session()
        var secure = ScreenContext(); secure.isSecure = true
        s.context.queue = [ScreenContext(), secure]  // fine at press, password field at release
        await s.dictate()
        #expect(s.inserter.inserted.isEmpty)
        #expect(s.inserter.copied == ["Hello world"])
        #expect(s.controller.state == .failed(.secureFieldAtStop))
        #expect(s.notices.isEmpty)
        #expect(s.history.isEmpty)
    }

    @Test func withoutAccessibilityTheTextGoesToTheClipboardWithANotice() async {
        let s = Session()
        s.inserter.canInsert = false
        await s.dictate()
        #expect(s.inserter.inserted.isEmpty)
        #expect(s.inserter.copied == ["Hello world"])
        #expect(s.controller.state == .failed(.accessibilityMissing))
        #expect(s.notices.count == 1)
        #expect(s.notices[0].contains("Accessibility"))
        #expect(s.history.count == 1)
    }

    @Test func engineErrorShowsFailureAndNotice() async {
        let s = Session()
        s.engine.result = .failure(Boom())
        await s.dictate()
        #expect(s.controller.state == .failed(.transcription("boom")))
        #expect(s.notices == ["boom"])
        #expect(s.inserter.inserted.isEmpty)
        #expect(s.history.isEmpty)
        #expect(s.events.last == .finished)
    }

    @Test func missingModelMessageReachesTheUser() async {
        let s = Session()
        s.engine.result = .failure(SpeechEngineError.modelMissing("ggml-x.bin"))
        await s.dictate()
        #expect(s.notices == [SpeechEngineError.modelMissing("ggml-x.bin").localizedDescription])
        #expect(s.notices.first?.contains("README") == true)
    }

    @Test(arguments: ["", "um uh", "øh, ehm."])
    func nothingToInsertGoesBackToIdle(_ transcript: String) async {
        let s = Session()
        s.engine.result = .success(transcript)
        await s.dictate()
        #expect(s.inserter.inserted.isEmpty)
        #expect(s.controller.state == .idle)
        #expect(s.history.isEmpty)
        #expect(s.events.last == .finished)
    }

    @Test func aiCleanupRunsOnlyWhenEnabled() async {
        let off = Session()
        await off.dictate()
        #expect(off.aiCalls.isEmpty)

        let on = Session()
        on.settings.aiCleanup = true
        await on.dictate()
        #expect(on.aiCalls == ["Hello world"])
        #expect(on.inserter.inserted == ["AI cleaned"])
        #expect(on.history[0].raw == "hello world")
    }

    @Test func insertionUsesTheContextAtStopNotAtPress() async {
        let s = Session()
        var atPress = ScreenContext(); atPress.before = "Hei"
        var atStop = ScreenContext(); atStop.before = "Ferdig.\n"
        s.context.queue = [atPress, atStop]
        await s.dictate()
        #expect(s.inserter.inserted == ["Hello world"])  // no leading space after a newline
    }

    @Test func languageComesFromSettingsAtStop() async {
        let s = Session()
        s.settings.language = "no"
        await s.dictate()
        #expect(s.engine.calls[0].language == "no")
        #expect(s.history[0].lang == "no")
    }

    @Test func microphoneErrorIsANoticeAndAbortsTheGesture() {
        let s = Session()
        s.recorder.startError = Boom()
        s.controller.begin()
        #expect(s.notices == ["Microphone error: boom"])
        #expect(s.has(.abortGesture))
        #expect(s.controller.state == .idle)  // no ✕: the recording never started
    }

    @Test func cancelStopsTheMicAndShowsNothing() {
        let s = Session()
        s.controller.begin()
        s.controller.showListening()
        s.controller.cancel()
        #expect(s.recorder.stops == 1)
        #expect(s.controller.state == .idle)
        #expect(!s.controller.micOn)
        #expect(s.engine.calls.isEmpty)
    }

    @Test func stopWithoutAnOpenMicOnlyReleasesTheHotkey() {
        let s = Session()
        s.controller.stop()
        #expect(s.events == [.finished])
        #expect(s.recorder.stops == 0)
    }

    @Test func handsFreeIsReportedAsItsOwnState() async {
        let s = Session()
        s.controller.begin()
        s.controller.enterHandsFree()
        #expect(s.controller.state == .handsFree)
        s.clock.addTimeInterval(30)
        s.controller.stop()
        await s.controller.pipeline?.value
        #expect(s.states == [.handsFree, .processing, .inserted])
    }

    @Test(arguments: [false, true])
    func theEngineIsWarmedOnceTheHoldIsConfirmed(_ handsFree: Bool) async throws {
        let s = Session()
        s.settings.language = "no"
        s.controller.begin()
        try await Task.sleep(for: .milliseconds(30))
        #expect(s.engine.warmUpCalls.isEmpty)  // a ⌃-shortcut must not page the model in
        if handsFree { s.controller.enterHandsFree() } else { s.controller.showListening() }
        for _ in 0..<100 where s.engine.warmUpCalls.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(s.engine.warmUpCalls == ["no"])
    }

    @Test func stateMapsToThePillStates() {
        #expect(DictationState.idle.pill == .idle)
        #expect(DictationState.listening.pill == .listening)
        #expect(DictationState.handsFree.pill == .handsFree)
        #expect(DictationState.processing.pill == .processing)
        #expect(DictationState.inserted.pill == .done)
        #expect(DictationState.failed(.secureField).pill == .failed)
    }

    @Test func onlyActionableFailuresHaveNotices() {
        #expect(DictationFailure.secureField.notice == nil)
        #expect(DictationFailure.secureFieldAtStop.notice == nil)
        #expect(DictationFailure.accessibilityMissing.notice != nil)
        #expect(DictationFailure.microphone("x").notice == "Microphone error: x")
        #expect(DictationFailure.transcription("y").notice == "y")
    }
}
