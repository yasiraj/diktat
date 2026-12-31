import AVFoundation
import DiktatObjC

enum RecorderError: LocalizedError {
    case noMicrophone
    var errorDescription: String? { "No microphone available." }
}

/// Records the default microphone as 16 kHz mono float samples (what Whisper expects).
///
/// The engine is reused between recordings (a new one takes ~100 ms longer to start) but thrown away as soon as
/// anything about it is in doubt: a configuration or default-device change, a format that no longer matches the
/// hardware, or any failure. All engine work happens on one serial queue, and every call into it is guarded
/// against NSException.
final class Recorder {
    private let makeInput: () -> AudioInput
    /// How long `stop()` waits for the audio that was spoken but not yet delivered (buffers are ~100 ms).
    private let drainTimeout: TimeInterval
    /// Longest `stop()` blocks its caller, e.g. behind a start that hangs on a Bluetooth mic.
    private let stopTimeout: TimeInterval
    private let retryDelays: [TimeInterval]
    /// Starting the audio engine can take seconds (e.g. Bluetooth mics waking up), so it never runs on the main thread.
    private let queue = DispatchQueue(label: "diktat.recorder")

    // Confined to `queue`.
    private var input: AudioInput?
    private var sink: TapSink?
    /// The hardware format the current tap was opened with.
    private var openedFormat: InputFormat?
    private(set) var isRecording = false
    private var session = 0
    private var reopens = 0
    private static let maxReopens = 10

    // Guarded by `lock`.
    private let lock = NSLock()
    private var samples: [Float] = []
    private var samplesSession = 0
    private var requested = 0

    /// Live mic level (RMS of each buffer) for the waveform. Called on the audio thread.
    var onLevel: ((Float) -> Void)?
    /// The microphone was lost mid-recording and couldn't be reopened. Called on the main queue; what was
    /// captured is still returned by `stop()`.
    var onInterrupted: ((Error) -> Void)?

    private let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    init(makeInput: @escaping () -> AudioInput = { EngineInput() }, drainTimeout: TimeInterval = 0.2,
         stopTimeout: TimeInterval = 3, retryDelays: [TimeInterval] = [0.3, 1.0]) {
        self.makeInput = makeInput
        self.drainTimeout = drainTimeout
        self.stopTimeout = stopTimeout
        self.retryDelays = retryDelays
    }

    /// Starts recording off the main thread; `completion` runs on the main queue with an error if it failed.
    func startAsync(_ completion: @escaping (Error?) -> Void) {
        lock.lock(); requested += 1; let id = requested; lock.unlock()
        queue.async {
            do {
                try self.start(id)
                DispatchQueue.main.async { completion(nil) }
            } catch {
                DispatchQueue.main.async { completion(error) }
            }
        }
    }

    /// Stops recording and returns the captured samples (waits for a start still in progress).
    func stop() -> [Float] { finish(drain: true) }

    /// Stops recording when the audio won't be used, without waiting for the last buffer.
    func discard() { _ = finish(drain: false) }

    /// True from the moment recording has started until stop.
    var isActive: Bool { queue.sync { isRecording } }

    /// Sets the engine up ahead of time so the next start is quicker. Doesn't open the microphone.
    func prepare() {
        queue.async { self.prepareIdle() }
    }

    /// The default input device changed, or the Mac woke up: don't trust the current engine.
    func inputDeviceChanged() {
        queue.async {
            if self.isRecording {
                self.reopen()
            } else {
                self.dropInput()
                self.prepareIdle()
            }
        }
    }

    // MARK: On `queue`

    private func start(_ id: Int) throws {
        guard !isRecording else { return }
        session = id
        reopens = 0
        lock.lock(); samples.removeAll(keepingCapacity: true); samplesSession = id; lock.unlock()
        do {
            try open()
        } catch {
            Log.dictation.error("mic start failed, retrying with a new engine: \(error.localizedDescription, privacy: .public)")
            try open()
        }
        isRecording = true
    }

    /// Taps and starts the engine. On failure the engine is torn down and dropped, so no tap is left behind.
    private func open() throws {
        do {
            // A cached engine whose format went stale is replaced before it can raise.
            if let old = input, try Self.guarded({ old.hardwareFormat.sampleRate != old.tapFormat.sampleRate }) {
                dropInput()
            }
            let input = currentInput()
            let format = try Self.guarded { input.hardwareFormat }
            guard format.isUsable, try Self.guarded({ input.tapFormat }).isUsable else { throw RecorderError.noMicrophone }
            let id = session
            let sink = TapSink(target: targetFormat) { [weak self] chunk in self?.append(chunk, session: id) }
            self.sink = sink
            try Self.guarded { input.installTap { buffer, time in sink.receive(buffer, at: time) } }
            try Self.guarded { input.prepare() }
            try Self.guarded { try input.start() }
            openedFormat = format
        } catch {
            sink = nil
            dropInput()
            throw error
        }
    }

    private func currentInput() -> AudioInput {
        if let input { return input }
        let new = makeInput()
        new.onConfigurationChange = { [weak self, weak new] in
            // Never release an engine from inside its own notification.
            self?.queue.async { if let self, let new { self.configurationChanged(new) } }
        }
        input = new
        return new
    }

    private func configurationChanged(_ changed: AudioInput) {
        guard changed === input else { return }  // an engine that was already replaced
        // Idle: just forget it. Preparing a new one here could answer one notification with another, forever.
        guard isRecording else { return dropInput() }
        // Starting a mic can itself post a change; an engine still running in the same format is fine.
        if (try? Self.guarded({ changed.isRunning && changed.hardwareFormat == openedFormat })) == true { return }
        reopen()
    }

    /// Mid-recording: keep what was captured and carry on with a new engine on the current device.
    private func reopen(attempt: Int = 0) {
        guard isRecording else { return }
        reopens += 1
        guard reopens <= Self.maxReopens else {
            // A device that keeps changing: give up, and say so once.
            if reopens == Self.maxReopens + 1 { interrupted(RecorderError.noMicrophone) }
            return
        }
        closeTap()
        dropInput()
        do {
            try open()
            Log.dictation.notice("input changed; recording continues")
        } catch {
            Log.dictation.error("couldn't reopen the mic: \(error.localizedDescription, privacy: .public)")
            if attempt < retryDelays.count {
                // A device that just connected can take a moment to report a usable format.
                let id = session
                queue.asyncAfter(deadline: .now() + retryDelays[attempt]) { [weak self] in
                    guard let self, self.session == id, self.input == nil else { return }
                    self.reopen(attempt: attempt + 1)
                }
            } else {
                interrupted(error)
            }
        }
    }

    private func interrupted(_ error: Error) {
        guard let onInterrupted else { return }
        DispatchQueue.main.async { onInterrupted(error) }
    }

    /// Removes the tap, stops the engine and collects what the converter still holds.
    private func closeTap() {
        if let input {
            do {
                try Self.guarded { input.removeTap() }
                try Self.guarded { input.stop() }
            } catch {
                Log.dictation.error("mic stop failed: \(error.localizedDescription, privacy: .public)")
                dropInput()
            }
        }
        sink?.close()
        sink = nil
    }

    private func dropInput() {
        guard let old = input else { return }
        input = nil
        try? Self.guarded { old.removeTap() }
        try? Self.guarded { old.stop() }
    }

    private func prepareIdle() {
        guard !isRecording else { return }
        do {
            let input = currentInput()
            guard try Self.guarded({ input.hardwareFormat }).isUsable else { return dropInput() }
            try Self.guarded { input.prepare() }
        } catch {
            dropInput()
        }
    }

    private func finish(drain: Bool) -> [Float] {
        let stoppedAt = AVAudioTime.seconds(forHostTime: mach_absolute_time())
        lock.lock(); let id = requested; lock.unlock()
        let done = DispatchSemaphore(value: 0)
        var result: [Float] = []
        queue.async {
            result = self.stopNow(drain: drain, at: stoppedAt)
            done.signal()
            // After the caller has its samples: preparing now makes the next start ~40 ms quicker.
            self.prepareIdle()
        }
        guard done.wait(timeout: .now() + stopTimeout) == .success else {
            // The queued stop still runs, and closes the mic, once whatever is blocking the queue returns.
            Log.dictation.error("mic stop timed out")
            lock.lock(); defer { lock.unlock() }
            return samplesSession == id ? samples : []
        }
        return result
    }

    private func stopNow(drain: Bool, at stoppedAt: TimeInterval) -> [Float] {
        guard isRecording else { return [] }
        // The words spoken just before release are still in the engine's buffer.
        if drain, let input, let sink, (try? Self.guarded({ input.isRunning })) == true {
            sink.waitForAudio(until: stoppedAt, timeout: drainTimeout)
        }
        closeTap()
        isRecording = false
        lock.lock(); defer { lock.unlock() }
        return samples
    }

    /// Audio thread. A late buffer from an earlier recording is ignored.
    private func append(_ chunk: UnsafeBufferPointer<Float>, session id: Int) {
        if let onLevel, !chunk.isEmpty {
            var sum: Float = 0
            for x in chunk { sum += x * x }
            onLevel((sum / Float(chunk.count)).squareRoot())
        }
        lock.lock(); defer { lock.unlock() }
        if samplesSession == id { samples.append(contentsOf: chunk) }
    }

    /// Runs `body`, turning a raised NSException into a thrown error.
    static func guarded<T>(_ body: () throws -> T) throws -> T {
        var result: Result<T, Error>?
        try DKTExceptionCatcher.run { result = Result { try body() } }
        return try result!.get()
    }

    static func rms(_ s: [Float]) -> Float {
        guard !s.isEmpty else { return 0 }
        var sum: Float = 0
        for x in s { sum += x * x }
        return (sum / Float(s.count)).squareRoot()
    }

    /// Writes 16-bit PCM mono WAV.
    static func writeWAV(_ s: [Float], sampleRate: Int = 16_000, to url: URL) throws {
        var data = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 2)) }
        let byteCount = UInt32(s.count * 2)
        data.append("RIFF".data(using: .ascii)!); u32(36 + byteCount)
        data.append("WAVE".data(using: .ascii)!)
        data.append("fmt ".data(using: .ascii)!); u32(16); u16(1); u16(1)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        data.append("data".data(using: .ascii)!); u32(byteCount)
        var pcm = [Int16](repeating: 0, count: s.count)
        // NaN would otherwise clamp to full scale (an audible click); treat it as silence.
        for i in s.indices { pcm[i] = s[i].isNaN ? 0 : Int16(max(-1, min(1, s[i])) * 32767) }
        pcm.withUnsafeBufferPointer { data.append(Data(buffer: $0)) }
        try data.write(to: url)
    }
}

/// Receives one tap's buffers and resamples them. The converter is built from the buffers themselves, and
/// rebuilt if their format changes, so it can't disagree with what the device delivers.
private final class TapSink {
    private let target: AVAudioFormat
    private let output: (UnsafeBufferPointer<Float>) -> Void
    private let lock = NSLock()
    private var converter: AVAudioConverter?
    private var sourceFormat: AVAudioFormat?
    private var closed = false
    /// Host time (seconds) up to which audio has arrived.
    private var covered: TimeInterval = 0
    private var wanted: TimeInterval?
    private let arrived = DispatchSemaphore(value: 0)

    init(target: AVAudioFormat, output: @escaping (UnsafeBufferPointer<Float>) -> Void) {
        self.target = target
        self.output = output
    }

    /// Audio thread.
    func receive(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime) {
        lock.lock(); defer { lock.unlock() }
        let rate = buffer.format.sampleRate
        guard !closed, rate > 0, buffer.format.channelCount > 0, buffer.frameLength > 0 else { return }
        convert(buffer)
        covered = time.isHostTimeValid
            ? AVAudioTime.seconds(forHostTime: time.hostTime) + Double(buffer.frameLength) / rate
            : .greatestFiniteMagnitude
        if let wanted, covered >= wanted { self.wanted = nil; arrived.signal() }
    }

    /// Blocks until the audio up to `time` has arrived, or `timeout` passes.
    func waitForAudio(until time: TimeInterval, timeout: TimeInterval) {
        lock.lock()
        if covered >= time { lock.unlock(); return }
        wanted = time
        lock.unlock()
        _ = arrived.wait(timeout: .now() + timeout)
    }

    /// Emits what the resampler still holds; later buffers are ignored.
    func close() {
        lock.lock(); defer { lock.unlock() }
        flush()
        closed = true
    }

    private func convert(_ original: AVAudioPCMBuffer) {
        // AVAudioConverter can't downmix every multi-channel layout (aggregate devices): use the first channel.
        let buffer = original.format.channelCount > 2 ? Self.firstChannel(of: original) ?? original : original
        if buffer.format != sourceFormat {
            flush()
            sourceFormat = buffer.format
            converter = AVAudioConverter(from: buffer.format, to: target)
            if converter == nil { Log.dictation.error("unsupported microphone format") }
        }
        guard let converter else { return }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        var fed = false
        emit(converter, capacity: capacity) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buffer
        }
    }

    private func flush() {
        guard let converter else { return }
        emit(converter, capacity: 4096) { _, status in status.pointee = .endOfStream; return nil }
        self.converter = nil
        sourceFormat = nil
    }

    private func emit(_ converter: AVAudioConverter, capacity: AVAudioFrameCount, from input: @escaping AVAudioConverterInputBlock) {
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var error: NSError?
        converter.convert(to: out, error: &error, withInputFrom: input)
        guard error == nil, out.frameLength > 0, let channel = out.floatChannelData?[0] else { return }
        output(UnsafeBufferPointer(start: channel, count: Int(out.frameLength)))
    }

    private static func firstChannel(of buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let source = buffer.floatChannelData,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: buffer.format.sampleRate,
                                         channels: 1, interleaved: false),
              let mono = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength),
              let destination = mono.floatChannelData?[0] else { return nil }
        mono.frameLength = buffer.frameLength
        for i in 0..<Int(buffer.frameLength) { destination[i] = source[0][i * buffer.stride] }
        return mono
    }
}
