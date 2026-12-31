import AVFoundation
import CoreAudio

struct InputFormat: Equatable {
    var sampleRate: Double
    var channels: UInt32
    /// With no microphone the engine reports 0 Hz and 0 channels.
    var isUsable: Bool { sampleRate > 0 && channels > 0 }
}

/// One audio engine wired to the default microphone: the seam between `Recorder` and AVAudioEngine, so the
/// failure paths are testable without a mic. Any method may raise an NSException; `Recorder` catches them.
/// An instance that has failed, or whose device changed, is thrown away rather than repaired.
protocol AudioInput: AnyObject {
    /// What the microphone delivers now.
    var hardwareFormat: InputFormat { get }
    /// What a tap would get. A long-lived engine can keep an old value here after the device changed.
    var tapFormat: InputFormat { get }
    var isRunning: Bool { get }
    /// Called on any thread when the engine's I/O configuration changed (the engine stops itself).
    var onConfigurationChange: (() -> Void)? { get set }
    func installTap(_ block: @escaping (AVAudioPCMBuffer, AVAudioTime) -> Void)
    func removeTap()
    func prepare()
    func start() throws
    func stop()
}

final class EngineInput: AudioInput {
    private let engine = AVAudioEngine()
    private var observer: NSObjectProtocol?
    var onConfigurationChange: (() -> Void)?

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in self?.onConfigurationChange?() }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    var hardwareFormat: InputFormat { Self.format(engine.inputNode.inputFormat(forBus: 0)) }
    var tapFormat: InputFormat { Self.format(engine.inputNode.outputFormat(forBus: 0)) }
    var isRunning: Bool { engine.isRunning }

    func installTap(_ block: @escaping (AVAudioPCMBuffer, AVAudioTime) -> Void) {
        // A nil format means "whatever the node has now": passing one is what raises "format mismatch".
        // macOS ignores the buffer size and delivers about 100 ms at a time.
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: nil, block: block)
    }

    func removeTap() { engine.inputNode.removeTap(onBus: 0) }
    func prepare() { engine.prepare() }
    func start() throws { try engine.start() }
    func stop() { engine.stop() }

    private static func format(_ f: AVAudioFormat) -> InputFormat {
        InputFormat(sampleRate: f.sampleRate, channels: f.channelCount)
    }
}

/// Calls `onChange` when the system's default input device changes (headphones connected, mic unplugged).
final class DefaultInputWatcher {
    private static var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultInputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
    private let block: AudioObjectPropertyListenerBlock

    init(_ onChange: @escaping () -> Void) {
        block = { _, _ in onChange() }
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &Self.address, .main, block)
    }

    deinit {
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &Self.address, .main, block)
    }
}
