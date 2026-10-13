import Testing
@testable import DiktatCore

/// Runs the real engine against a fake `whisper-cli` shell script, so no model or Homebrew install is needed.
@Suite struct WhisperCLIEngineTests {
    /// Writes a fake CLI that records the `-f` wav path to `capture`, then runs `body`.
    private func fakeCLI(in dir: URL, capture: URL, body: String) throws -> String {
        let script = dir.appendingPathComponent("fake-whisper-cli")
        let text = """
        #!/bin/sh
        while [ $# -gt 0 ]; do
          case "$1" in -f) wav="$2" ;; esac
          shift
        done
        [ -f "$wav" ] && echo "$wav" > '\(capture.path)'
        \(body)
        """
        try text.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script.path
    }

    private func installModels(in dir: URL) throws {
        try Data().write(to: dir.appendingPathComponent(Transcriber.norwegianModelName))
        try Data().write(to: dir.appendingPathComponent(Transcriber.multilingualModelName))
    }

    @Test func returnsCleanedOutputAndDeletesWav() async throws {
        try await withTempDir { tmp in
            let models = tmp.appendingPathComponent("models"), work = tmp.appendingPathComponent("work"), bin = tmp.appendingPathComponent("bin")
            for d in [models, work, bin] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
            try installModels(in: models)
            let capture = tmp.appendingPathComponent("wavpath.txt")
            let cli = try fakeCLI(in: bin, capture: capture, body: "printf '[BLANK_AUDIO]\\n Hei der \\n'")
            let engine = WhisperCLIEngine(cliPath: cli, modelsDirectory: models, tempDirectory: work, threads: 2)

            let text = try await engine.transcribe(samples: [0, 0.5, -0.5], language: "no", prompt: "")

            #expect(text == "Hei der")
            let wavPath = try String(contentsOf: capture, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            #expect(wavPath.hasPrefix(work.path))
            #expect(!FileManager.default.fileExists(atPath: wavPath))
            #expect(fileCount(in: work) == 0)
        }
    }

    @Test func nonZeroExitThrowsAndStillDeletesWav() async throws {
        try await withTempDir { tmp in
            let models = tmp.appendingPathComponent("models"), work = tmp.appendingPathComponent("work"), bin = tmp.appendingPathComponent("bin")
            for d in [models, work, bin] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
            try installModels(in: models)
            let cli = try fakeCLI(in: bin, capture: tmp.appendingPathComponent("c.txt"), body: "echo oops; exit 3")
            let engine = WhisperCLIEngine(cliPath: cli, modelsDirectory: models, tempDirectory: work, threads: 2)

            await #expect(throws: SpeechEngineError.processFailed(3)) {
                _ = try await engine.transcribe(samples: [0.1], language: "en", prompt: "x")
            }
            #expect(fileCount(in: work) == 0)
        }
    }

    @Test func missingCLIThrows() async throws {
        let engine = WhisperCLIEngine(cliPath: nil, modelsDirectory: URL(fileURLWithPath: "/nonexistent"), threads: 2)
        await #expect(throws: SpeechEngineError.cliNotFound) {
            _ = try await engine.transcribe(samples: [0.1], language: "en", prompt: "")
        }
    }

    @Test func missingModelThrowsWithoutWritingAnything() async throws {
        try await withTempDir { tmp in
            let work = tmp.appendingPathComponent("work")
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let engine = WhisperCLIEngine(cliPath: "/bin/echo", modelsDirectory: tmp, tempDirectory: work, threads: 2)
            await #expect(throws: SpeechEngineError.modelMissing(Transcriber.norwegianModelName)) {
                _ = try await engine.transcribe(samples: [0.1], language: "no", prompt: "")
            }
            #expect(fileCount(in: work) == 0)
        }
    }

    @Test func failedWavWriteLeavesNoFile() async throws {
        try await withTempDir { tmp in
            try installModels(in: tmp)
            let missingDir = tmp.appendingPathComponent("does-not-exist")
            let engine = WhisperCLIEngine(cliPath: "/bin/echo", modelsDirectory: tmp, tempDirectory: missingDir, threads: 2)
            await #expect(throws: (any Error).self) {
                _ = try await engine.transcribe(samples: [0.1], language: "en", prompt: "")
            }
        }
    }

    @Test func largeOutputDoesNotDeadlock() async throws {
        try await withTempDir { tmp in
            let models = tmp.appendingPathComponent("models"), work = tmp.appendingPathComponent("work"), bin = tmp.appendingPathComponent("bin")
            for d in [models, work, bin] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
            try installModels(in: models)
            // ~300 KB on stdout, well past the 64 KB pipe buffer.
            let cli = try fakeCLI(in: bin, capture: tmp.appendingPathComponent("c.txt"),
                                  body: "i=0; while [ $i -lt 30000 ]; do echo 'word word'; i=$((i+1)); done")
            let engine = WhisperCLIEngine(cliPath: cli, modelsDirectory: models, tempDirectory: work, threads: 2)
            let text = try await engine.transcribe(samples: [0.1], language: "en", prompt: "")
            #expect(text.hasPrefix("word word word word"))
            #expect(text.count > 250_000)
        }
    }

    @Test func argumentsIncludePromptOnlyWhenGiven() {
        let model = URL(fileURLWithPath: "/m.bin"), wav = URL(fileURLWithPath: "/a.wav")
        let without = WhisperCLIEngine.arguments(model: model, wav: wav, language: "no", prompt: "", threads: 4)
        #expect(without == ["-m", "/m.bin", "-f", "/a.wav", "-l", "no", "-nt", "-np", "-t", "4"])
        let with = WhisperCLIEngine.arguments(model: model, wav: wav, language: "en", prompt: "Diktat, Velga", threads: 4)
        #expect(Array(with.suffix(2)) == ["--prompt", "Diktat, Velga"])
    }

    @Test func staleSweepRemovesOnlyOldDiktatWavs() async throws {
        try await withTempDir { tmp in
            let old = tmp.appendingPathComponent("diktat-old.wav"), fresh = tmp.appendingPathComponent("diktat-fresh.wav")
            let other = tmp.appendingPathComponent("other.wav"), notWav = tmp.appendingPathComponent("diktat-x.txt")
            for u in [old, fresh, other, notWav] { try Data([1]).write(to: u) }
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-7200)], ofItemAtPath: old.path)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-7200)], ofItemAtPath: other.path)

            WhisperCLIEngine.removeStaleTempFiles(in: tmp, olderThan: 3600)

            #expect(!FileManager.default.fileExists(atPath: old.path))
            #expect(FileManager.default.fileExists(atPath: fresh.path))
            #expect(FileManager.default.fileExists(atPath: other.path))
            #expect(FileManager.default.fileExists(atPath: notWav.path))
        }
    }
}
