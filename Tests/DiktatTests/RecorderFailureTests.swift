import AVFoundation
import Testing
@testable import DiktatCore

/// An engine that needs no microphone: tests make it raise, change its format and deliver buffers.
private final class FakeInput: AudioInput {
    enum Step: Hashable { case installTap, removeTap, start }

    var hardwareFormat = InputFormat(sampleRate: 48_000, channels: 1)
    var staleTapFormat: InputFormat?
    var tapFormat: InputFormat { staleTapFormat ?? hardwareFormat }
    var isRunning = false
    var onConfigurationChange: (() -> Void)?
    var raises: Set<Step> = []
    var startError: Error?
    var startDelay: TimeInterval = 0
    private(set) var installs = 0, removes = 0, starts = 0
    private(set) var tap: ((AVAudioPCMBuffer, AVAudioTime) -> Void)?

    private func raise(if step: Step) {
        guard raises.contains(step) else { return }
        NSException(name: .internalInconsistencyException, reason: "injected \(step)", userInfo: nil).raise()
    }

    func installTap(_ block: @escaping (AVAudioPCMBuffer, AVAudioTime) -> Void) {
        installs += 1
        raise(if: .installTap)
        // The same thing AVAudioEngine does for a second tap on a bus.
        if tap != nil { NSException(name: .internalInconsistencyException, reason: "second tap", userInfo: nil).raise() }
        tap = block
    }
    func removeTap() { removes += 1; raise(if: .removeTap); tap = nil }
    func prepare() {}
    func start() throws {
        starts += 1
        if startDelay > 0 { Thread.sleep(forTimeInterval: startDelay) }
        raise(if: .start)
        if let startError { throw startError }
        isRunning = true
    }
    func stop() { isRunning = false }

    /// `seconds` of a constant signal, stamped as captured at `hostSeconds` (default: well in the future, so
    /// `stop()` has nothing to wait for).
    func deliver(_ seconds: Double, rate: Double = 48_000, channels: AVAudioChannelCount = 1,
                 value: Float = 0.5, hostSeconds: Double? = nil, to block: ((AVAudioPCMBuffer, AVAudioTime) -> Void)? = nil) {
        // More than two channels need an explicit layout, as an aggregate device has.
        let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | channels)!
        let format = channels > 2
            ? AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, interleaved: false, channelLayout: layout)
            : AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: channels, interleaved: false)!
        let frames = AVAudioFrameCount(seconds * rate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for c in 0..<Int(channels) {
            for i in 0..<Int(frames) { buffer.floatChannelData![c][i] = value }
        }
        let now = AVAudioTime.seconds(forHostTime: mach_absolute_time())
        let time = AVAudioTime(hostTime: AVAudioTime.hostTime(forSeconds: hostSeconds ?? now + 60))
        (block ?? tap)?(buffer, time)
    }
}

/// Hands out engines in order, so a test can see which one the recorder used.
private final class Factory {
    private var planned: [FakeInput]
    private(set) var made: [FakeInput] = []
    init(_ planned: [FakeInput] = []) { self.planned = planned }
    func make() -> FakeInput {
        let next = planned.isEmpty ? FakeInput() : planned.removeFirst()
        made.append(next)
        return next
    }
}

private func faulty(_ configure: (FakeInput) -> Void) -> FakeInput {
    let input = FakeInput()
    configure(input)
    return input
}

private extension Recorder {
    func started() async -> Error? {
        await withCheckedContinuation { done in startAsync { done.resume(returning: $0) } }
    }
}

private func recorder(_ factory: Factory, drain: TimeInterval = 0.2, stopTimeout: TimeInterval = 3) -> Recorder {
    Recorder(makeInput: factory.make, drainTimeout: drain, stopTimeout: stopTimeout, retryDelays: [0.02, 0.02])
}

/// Sample count after resampling to 16 kHz, allowing for the resampler's edges.
private func expectSeconds(_ samples: [Float], _ seconds: Double, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(abs(samples.count - Int(seconds * 16_000)) <= 48, "got \(samples.count) samples", sourceLocation: sourceLocation)
}

@Suite struct RecorderFailureTests {
    @Test(arguments: [0, 1])
    func anExceptionWhileStartingRetriesWithANewEngine(_ step: Int) async {
        let bad = faulty { $0.raises = [step == 0 ? .installTap : .start] }
        let factory = Factory([bad])
        let r = recorder(factory)
        #expect(await r.started() == nil)
        #expect(factory.made.count == 2)
        #expect(bad.tap == nil, "the failed engine was left tapped")
        factory.made[1].deliver(0.5)
        expectSeconds(r.stop(), 0.5)
    }

    @Test func failingTwiceReportsAnErrorAndTheNextStartWorks() async {
        let factory = Factory([faulty { $0.raises = [.installTap] }, faulty { $0.raises = [.installTap] }])
        let r = recorder(factory)
        let error = await r.started()
        #expect(error?.localizedDescription == "injected installTap")
        #expect(!r.isActive)
        #expect(r.stop().isEmpty)

        #expect(await r.started() == nil)
        #expect(factory.made.count == 3)
        #expect(r.isActive)
        factory.made[2].deliver(0.5)
        expectSeconds(r.stop(), 0.5)
    }

    @Test func aThrownStartErrorLeavesNoTapBehind() async {
        let first = faulty { $0.startError = Boom() }, second = faulty { $0.startError = Boom() }
        let factory = Factory([first, second])
        let r = recorder(factory)
        #expect(await r.started()?.localizedDescription == "boom")
        #expect(first.tap == nil && second.tap == nil)
        #expect(!r.isActive)
        #expect(await r.started() == nil)
    }

    @Test(arguments: [InputFormat(sampleRate: 0, channels: 0), InputFormat(sampleRate: 48_000, channels: 0)])
    func noMicrophoneIsAnErrorNotATap(_ format: InputFormat) async {
        let factory = Factory([faulty { $0.hardwareFormat = format }, faulty { $0.hardwareFormat = format }])
        let r = recorder(factory)
        #expect(await r.started() is RecorderError)
        #expect(factory.made.allSatisfy { $0.installs == 0 })
        #expect(!r.isActive)
        #expect(await r.started() == nil)
    }

    @Test func aDoubleStartInstallsOneTapAndKeepsTheAudio() async {
        let factory = Factory()
        let r = recorder(factory)
        #expect(await r.started() == nil)
        factory.made[0].deliver(0.3)
        #expect(await r.started() == nil)
        #expect(factory.made.count == 1)
        #expect(factory.made[0].installs == 1)
        expectSeconds(r.stop(), 0.3)
    }

    @Test func theEngineIsReusedBetweenRecordings() async {
        let factory = Factory()
        let r = recorder(factory)
        for _ in 0..<3 {
            #expect(await r.started() == nil)
            factory.made[0].deliver(0.1)
            expectSeconds(r.stop(), 0.1)
        }
        #expect(factory.made.count == 1)
    }

    @Test func aCachedEngineWithAStaleFormatIsReplacedBeforeTapping() async {
        let factory = Factory()
        let r = recorder(factory)
        #expect(await r.started() == nil)
        _ = r.stop()
        let old = factory.made[0]
        old.staleTapFormat = old.hardwareFormat
        old.hardwareFormat = InputFormat(sampleRate: 24_000, channels: 1)  // headphones connected
        #expect(await r.started() == nil)
        #expect(old.installs == 1)
        #expect(factory.made.count == 2)
    }

    @Test(arguments: [true, false])
    func aDeviceChangeWhileIdleDropsTheEngine(_ viaNotification: Bool) async {
        let factory = Factory()
        let r = recorder(factory)
        #expect(await r.started() == nil)
        _ = r.stop()
        _ = r.isActive  // let the post-stop work run
        if viaNotification { factory.made[0].onConfigurationChange?() } else { r.inputDeviceChanged() }
        _ = r.isActive
        // A default-device change prepares the next engine right away; a notification only forgets the old one.
        #expect(factory.made.count == (viaNotification ? 1 : 2))
        #expect(await r.started() == nil)
        #expect(factory.made.count == 2)
        #expect(factory.made[1].installs == 1)
        #expect(factory.made[0].installs == 1)
    }

    @Test func audioIsResampledFromTheBuffersOwnFormatEvenWhenItChanges() async {
        let factory = Factory()
        let r = recorder(factory)
        #expect(await r.started() == nil)
        let input = factory.made[0]
        for _ in 0..<5 { input.deliver(0.1) }                        // 48 kHz mono
        for _ in 0..<5 { input.deliver(0.1, rate: 24_000) }          // a headset took over
        input.deliver(0.5, rate: 44_100, channels: 2)
        input.deliver(0.5, rate: 48_000, channels: 4)
        let samples = r.stop()
        expectSeconds(samples, 2.0)
        #expect(abs(Recorder.rms(samples) - 0.5) < 0.03)
    }

    @Test(arguments: [true, false])
    func aDeviceChangeWhileRecordingKeepsTheAudioAndContinues(_ viaNotification: Bool) async {
        let factory = Factory()
        let r = recorder(factory)
        #expect(await r.started() == nil)
        let first = factory.made[0]
        first.deliver(0.5)
        let oldTap = first.tap
        if viaNotification {
            first.isRunning = false  // the engine stops itself
            first.onConfigurationChange?()
        } else {
            r.inputDeviceChanged()
        }
        _ = r.isActive
        #expect(factory.made.count == 2)
        #expect(first.tap == nil)
        first.deliver(1, to: oldTap)  // a late buffer from the old engine
        factory.made[1].deliver(0.25, rate: 24_000)
        expectSeconds(r.stop(), 0.75)
    }

    @Test func aChangeNoticeFromAHealthyEngineIsIgnored() async {
        let factory = Factory()
        let r = recorder(factory)
        #expect(await r.started() == nil)
        factory.made[0].onConfigurationChange?()
        _ = r.isActive
        #expect(factory.made.count == 1)
        #expect(factory.made[0].installs == 1)
        _ = r.stop()
    }

    @Test func losingTheMicWhileRecordingReportsItAndKeepsTheAudio() async {
        let dead = InputFormat(sampleRate: 0, channels: 0)
        let factory = Factory([FakeInput()] + (0..<3).map { _ in faulty { $0.hardwareFormat = dead } })
        let r = recorder(factory)
        #expect(await r.started() == nil)
        factory.made[0].deliver(0.5)
        let error: Error = await withCheckedContinuation { done in
            r.onInterrupted = { done.resume(returning: $0) }
            r.inputDeviceChanged()
        }
        #expect(error is RecorderError)
        #expect(r.isActive)
        expectSeconds(r.stop(), 0.5)
        #expect(!r.isActive)
        #expect(await r.started() == nil)
    }

    @Test func aMicThatNeverSettlesIsReportedOnce() async {
        let factory = Factory()
        let r = recorder(factory)
        #expect(await r.started() == nil)
        factory.made[0].deliver(0.5)
        var reports = 0
        r.onInterrupted = { _ in reports += 1 }
        for _ in 0..<13 {
            r.inputDeviceChanged()
            _ = r.isActive
        }
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        #expect(reports == 1)
        expectSeconds(r.stop(), 0.5)
    }

    @Test func anExceptionWhileStoppingStillReturnsTheAudio() async {
        let factory = Factory()
        let r = recorder(factory)
        #expect(await r.started() == nil)
        factory.made[0].deliver(0.5)
        factory.made[0].raises = [.removeTap]
        expectSeconds(r.stop(), 0.5)
        #expect(!r.isActive)
        #expect(await r.started() == nil)
        #expect(factory.made.count == 2)
    }

    @Test func stopWaitsForTheBufferStillInFlight() async {
        let factory = Factory()
        let r = recorder(factory, drain: 2)
        #expect(await r.started() == nil)
        let input = factory.made[0]
        let now = AVAudioTime.seconds(forHostTime: mach_absolute_time())
        input.deliver(0.1, hostSeconds: now - 0.15)
        // Its own thread: GCD's shared queues can be busy for seconds while other suites run.
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 0.08)
            input.deliver(0.1, hostSeconds: now - 0.05 + 0.08)
        }
        expectSeconds(r.stop(), 0.2)
    }

    @Test func stopGivesUpOnABufferThatNeverComes() async {
        let r = recorder(Factory(), drain: 0.05)
        #expect(await r.started() == nil)
        let began = Date()
        #expect(r.stop().isEmpty)
        #expect(Date().timeIntervalSince(began) < 1)
    }

    @Test func stopDoesNotHangBehindAStuckStartAndNeverReturnsOldAudio() async {
        let factory = Factory()
        let r = recorder(factory, stopTimeout: 0.1)
        #expect(await r.started() == nil)
        factory.made[0].deliver(0.5)
        expectSeconds(r.stop(), 0.5)

        factory.made[0].startDelay = 0.6
        r.startAsync { _ in }
        let began = Date()
        #expect(r.stop().isEmpty)
        #expect(Date().timeIntervalSince(began) < 0.5)
        #expect(!r.isActive)  // the queued stop still closed the mic
        #expect(factory.made[0].tap == nil)
    }

    /// No fake: a real AVAudioEngine exception (no mic or permission involved) comes back as a Swift error.
    @Test func realAVAudioEngineExceptionsAreCaught() throws {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        engine.connect(player, to: engine.mainMixerNode, format: format)
        player.installTap(onBus: 0, bufferSize: 1024, format: nil) { _, _ in }
        #expect(throws: (any Error).self) {
            try Recorder.guarded { player.installTap(onBus: 0, bufferSize: 1024, format: nil) { _, _ in } }
        }
        player.removeTap(onBus: 0)
    }
}
