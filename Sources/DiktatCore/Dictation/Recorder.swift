import AVFoundation

/// Records the default microphone as 16 kHz mono float samples (what Whisper expects).
final class Recorder {
    private let engine = AVAudioEngine()
    private var samples: [Float] = []
    private let lock = NSLock()
    private(set) var isRecording = false
    /// Starting the audio engine can take seconds (e.g. Bluetooth mics waking up), so it never runs on the main thread.
    private let queue = DispatchQueue(label: "diktat.recorder")
    /// Live mic level (RMS of each buffer) for the waveform. Called on the audio thread.
    var onLevel: ((Float) -> Void)?

    private let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    /// Starts recording off the main thread; `completion` runs on the main queue with an error if it failed.
    func startAsync(_ completion: @escaping (Error?) -> Void) {
        queue.async {
            do {
                try self.start()
                DispatchQueue.main.async { completion(nil) }
            } catch {
                DispatchQueue.main.async { completion(error) }
            }
        }
    }

    private func start() throws {
        guard !isRecording else { return }
        lock.lock(); samples.removeAll(keepingCapacity: true); lock.unlock()

        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard let converter = AVAudioConverter(from: inFormat, to: targetFormat) else {
            throw NSError(domain: "Diktat", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unsupported microphone format"])
        }
        let ratio = targetFormat.sampleRate / inFormat.sampleRate

        input.installTap(onBus: 0, bufferSize: 1024, format: inFormat) { [weak self] buffer, _ in
            guard let self else { return }
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
            guard let out = AVAudioPCMBuffer(pcmFormat: self.targetFormat, frameCapacity: capacity) else { return }
            var fed = false
            var error: NSError?
            converter.convert(to: out, error: &error) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true
                status.pointee = .haveData
                return buffer
            }
            guard error == nil, let ch = out.floatChannelData?[0] else { return }
            let chunk = UnsafeBufferPointer(start: ch, count: Int(out.frameLength))
            if let onLevel = self.onLevel, !chunk.isEmpty {
                var sum: Float = 0
                for x in chunk { sum += x * x }
                onLevel((sum / Float(chunk.count)).squareRoot())
            }
            self.lock.lock(); self.samples.append(contentsOf: chunk); self.lock.unlock()
        }
        engine.prepare()
        do { try engine.start() } catch {
            // Otherwise the next start installs a second tap on bus 0, which raises an exception.
            input.removeTap(onBus: 0)
            throw error
        }
        isRecording = true
    }

    /// Stops recording and returns the captured samples (waits for a start still in progress).
    func stop() -> [Float] {
        queue.sync { stopNow() }
    }

    /// True from the moment a start is requested until stop — safe to read on the main thread.
    var isActive: Bool { queue.sync { isRecording } }

    private func stopNow() -> [Float] {
        guard isRecording else { return [] }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRecording = false
        lock.lock(); defer { lock.unlock() }
        return samples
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
