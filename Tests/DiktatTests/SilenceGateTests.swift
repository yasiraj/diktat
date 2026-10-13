import Testing
@testable import DiktatCore

@Suite struct SilenceGateTests {
    /// A sine wave whose RMS is amplitude / sqrt(2).
    private func tone(amplitude: Float, count: Int = 16_000) -> [Float] {
        (0..<count).map { amplitude * sin(Float($0) * 2 * .pi * 220 / 16_000) }
    }

    @Test func emptyAndDigitalSilenceAreSilent() {
        #expect(SilenceGate.isSilent([]))
        #expect(SilenceGate.isSilent([Float](repeating: 0, count: 16_000)))
    }

    @Test func humAndRoomNoiseAreSilent() {
        // Mains hum and quiet room noise measured in the benchmark corpus: RMS 0.0086 and 0.0091.
        #expect(SilenceGate.isSilent(tone(amplitude: 0.012)))
    }

    @Test func quietSpeechIsNotSilent() {
        // The quietest speech in the benchmark corpus is RMS 0.086.
        #expect(!SilenceGate.isSilent(tone(amplitude: 0.12)))
    }

    @Test func thresholdIsAnRMSNotAPeak() {
        // A single loud click has a high peak but almost no energy: still silence.
        var clicks = [Float](repeating: 0, count: 16_000)
        clicks[100] = 1
        #expect(SilenceGate.isSilent(clicks))
    }

    @Test func silenceNeverReachesTheCLI() async throws {
        try await withTempDir { tmp in
            let models = tmp.appendingPathComponent("models"), work = tmp.appendingPathComponent("work")
            for d in [models, work] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
            try Data().write(to: models.appendingPathComponent(Transcriber.norwegianModelName))
            try Data().write(to: models.appendingPathComponent(Transcriber.multilingualModelName))
            // Whatever the CLI would print, it must not be called: "/bin/echo" would return its arguments.
            let engine = WhisperCLIEngine(cliPath: "/bin/echo", modelsDirectory: models, tempDirectory: work, threads: 2)
            let text = try await engine.transcribe(samples: [Float](repeating: 0, count: 16_000), language: "en", prompt: "")
            #expect(text == "")
            #expect(fileCount(in: work) == 0)
        }
    }
}
