import Testing
@testable import DiktatCore

/// Minimal RIFF/WAVE reader for checking what `Recorder.writeWAV` produced.
struct WAVFile {
    let riffSize: UInt32, fmtSize: UInt32, format: UInt16, channels: UInt16
    let sampleRate: UInt32, byteRate: UInt32, blockAlign: UInt16, bitsPerSample: UInt16
    let dataSize: UInt32
    let samples: [Int16]
    let totalBytes: Int

    init(_ d: Data) throws {
        func u32(_ o: Int) -> UInt32 { (0..<4).reduce(0) { $0 | UInt32(d[o + $1]) << (8 * UInt32($1)) } }
        func u16(_ o: Int) -> UInt16 { UInt16(d[o]) | UInt16(d[o + 1]) << 8 }
        func tag(_ o: Int) -> String { String(decoding: d[o..<o + 4], as: UTF8.self) }
        guard d.count >= 44, tag(0) == "RIFF", tag(8) == "WAVE", tag(12) == "fmt ", tag(36) == "data" else {
            throw NSError(domain: "WAV", code: 1)
        }
        totalBytes = d.count
        riffSize = u32(4); fmtSize = u32(16); format = u16(20); channels = u16(22)
        sampleRate = u32(24); byteRate = u32(28); blockAlign = u16(32); bitsPerSample = u16(34)
        dataSize = u32(40)
        samples = stride(from: 44, to: min(d.count, 44 + Int(dataSize)), by: 2).map { Int16(bitPattern: u16($0)) }
    }
}

@Suite struct RecorderTests {
    private func write(_ samples: [Float], rate: Int = 16_000) async throws -> WAVFile {
        try await withTempDir { dir in
            let url = dir.appendingPathComponent("t.wav")
            try Recorder.writeWAV(samples, sampleRate: rate, to: url)
            return try WAVFile(Data(contentsOf: url))
        }
    }

    @Test func headerDescribes16kMono16BitPCM() async throws {
        let wav = try await write(Array(repeating: 0.25, count: 1600))
        #expect(wav.format == 1)            // PCM
        #expect(wav.channels == 1)
        #expect(wav.sampleRate == 16_000)
        #expect(wav.byteRate == 32_000)
        #expect(wav.blockAlign == 2)
        #expect(wav.bitsPerSample == 16)
        #expect(wav.fmtSize == 16)
    }

    @Test func lengthFieldsMatchTheData() async throws {
        let wav = try await write(Array(repeating: 0, count: 1000))
        #expect(wav.dataSize == 2000)
        #expect(wav.riffSize == 36 + 2000)
        #expect(wav.totalBytes == 44 + 2000)
        #expect(wav.samples.count == 1000)
    }

    @Test func customSampleRateIsWritten() async throws {
        let wav = try await write([0, 0], rate: 44_100)
        #expect(wav.sampleRate == 44_100)
        #expect(wav.byteRate == 88_200)
    }

    @Test func emptyInputIsAValidHeaderOnlyFile() async throws {
        let wav = try await write([])
        #expect(wav.dataSize == 0)
        #expect(wav.totalBytes == 44)
        #expect(wav.samples.isEmpty)
    }

    @Test func samplesAreScaledAndClamped() async throws {
        let wav = try await write([0, 1, -1, 0.5, -0.5, 2, -3])
        #expect(wav.samples == [0, 32767, -32767, 16383, -16383, 32767, -32767])
    }

    @Test func nanIsSilenceNotFullScale() async throws {
        let wav = try await write([0.1, .nan, 0.1])
        #expect(wav.samples[1] == 0)
    }

    @Test(arguments: [Float.infinity, -.infinity])
    func infinityClampsToFullScale(_ bad: Float) async throws {
        let wav = try await write([bad])
        #expect(abs(Int(wav.samples[0])) == 32767)
    }

    @Test func rmsOfSilenceAndSignal() {
        #expect(Recorder.rms([]) == 0)
        #expect(Recorder.rms([0, 0, 0]) == 0)
        #expect(abs(Recorder.rms([0.5, -0.5, 0.5, -0.5]) - 0.5) < 1e-6)
        #expect(abs(Recorder.rms([1]) - 1) < 1e-6)
    }
}
