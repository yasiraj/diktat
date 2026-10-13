import Testing
@testable import DiktatCore

struct NormalizeCase: Sendable, CustomTestStringConvertible {
    let input: String
    let expected: String
    init(_ input: String, _ expected: String) { self.input = input; self.expected = expected }
    var testDescription: String { input }
}

let normalizeCases: [NormalizeCase] = [
    NormalizeCase("Hello, World!", "hello world"),
    NormalizeCase("Let's go.", "let s go"),
    NormalizeCase("Push it to GitHub", "push it 2 github"),
    NormalizeCase("  a \n\t b  ", "a b"),
    NormalizeCase("Xcode-prosjektet", "xcode prosjektet"),
    NormalizeCase("Blåbær på øya", "blåbær på øya"),
    NormalizeCase("Info.plist", "info plist"),
    NormalizeCase("ten dollars", "10 dollars"),
    NormalizeCase("twenty three", "23"),
    NormalizeCase("tjue tre", "23"),
    NormalizeCase("two hundred", "200"),
    NormalizeCase("one hundred", "100"),
    NormalizeCase("version one point two", "version 1 2"),
    NormalizeCase("versjon én punkt to", "versjon 1 2"),
    NormalizeCase("version 1.2", "version 1 2"),
    NormalizeCase("port 3000", "port 3000"),
    NormalizeCase("Let's meet at 3:30", "let s meet at 3 30"),
    // Articles are not numbers, so "en dag" stays as written.
    NormalizeCase("en dag", "en dag"),
    // Known limit: a time spoken in words is not the same as digits.
    NormalizeCase("halv fire", "halv 4"),
]

@Suite struct BenchMetricsTests {
    @Test("normalize", arguments: normalizeCases)
    func normalize(_ c: NormalizeCase) {
        #expect(TextMetrics.normalize(c.input) == c.expected)
    }

    @Test func identicalTextHasNoErrors() {
        #expect(TextMetrics.wer(hypothesis: "the cat sat", reference: "The cat sat.") == ErrorCount(errors: 0, ref: 3))
    }

    @Test func substitutionCountsOnce() {
        let e = TextMetrics.wer(hypothesis: "the cat sit down", reference: "the cat sat down")
        #expect(e == ErrorCount(errors: 1, ref: 4))
        #expect(e.rate == 0.25)
    }

    @Test func deletionAndInsertion() {
        #expect(TextMetrics.wer(hypothesis: "a c d", reference: "a b c d") == ErrorCount(errors: 1, ref: 4))
        #expect(TextMetrics.wer(hypothesis: "a b c", reference: "a b") == ErrorCount(errors: 1, ref: 2))
    }

    @Test func werCanExceedOne() {
        #expect(TextMetrics.wer(hypothesis: "x y z w", reference: "a").rate == 4)
    }

    @Test func numberWordsAgainstDigitsMatch() {
        #expect(TextMetrics.wer(hypothesis: "version 1.2 out", reference: "version one point two out").errors == 0)
        #expect(TextMetrics.wer(hypothesis: "versjon 1.2", reference: "versjon én punkt to").errors == 0)
    }

    @Test func emptyReferenceHasNoRate() {
        let e = TextMetrics.wer(hypothesis: "you", reference: "")
        #expect(e.rate == nil)
        #expect(e.errors == 1)
    }

    @Test func emptyHypothesisDeletesEverything() {
        #expect(TextMetrics.wer(hypothesis: "", reference: "a b c") == ErrorCount(errors: 3, ref: 3))
    }

    @Test func cerIsCharacterLevel() {
        // kitten -> sitting is three edits over the seven reference characters.
        #expect(TextMetrics.cer(hypothesis: "kitten", reference: "sitting") == ErrorCount(errors: 3, ref: 7))
    }

    @Test(arguments: [([] as [Int], [1, 2, 3], 3), ([1, 2, 3], [], 3), ([1, 2, 3], [1, 2, 3], 0), ([1, 2, 3], [1, 3], 1)])
    func editDistance(_ a: [Int], _ b: [Int], _ expected: Int) {
        #expect(TextMetrics.editDistance(a, b) == expected)
    }

    @Test func percentileIsNearestRank() {
        let values = (1...10).map(Double.init)
        #expect(TextMetrics.percentile(values, 0.5) == 5)
        #expect(TextMetrics.percentile(values, 0.9) == 9)
        #expect(TextMetrics.percentile([7], 0.9) == 7)
        #expect(TextMetrics.percentile([], 0.5) == 0)
    }

    @Test func errorCountsAdd() {
        let sum = [ErrorCount(errors: 1, ref: 4), ErrorCount(errors: 2, ref: 6)].reduce(ErrorCount(), +)
        #expect(sum == ErrorCount(errors: 3, ref: 10))
        #expect(sum.rate == 0.3)
    }
}

@Suite struct BenchHarnessTests {
    @Test func wavRoundTrip() async throws {
        try await withTempDir { dir in
            let url = dir.appendingPathComponent("clip.wav")
            try Recorder.writeWAV([0, 0.5, -0.5, 1, -1], to: url)
            let samples = try WAVReader.read(url)
            #expect(samples.count == 5)
            #expect(abs(samples[1] - 0.5) < 0.001)
            #expect(abs(samples[4] + 1) < 0.001)
        }
    }

    @Test func wavRejectsOtherRates() async throws {
        try await withTempDir { dir in
            let url = dir.appendingPathComponent("eight-k.wav")
            try Recorder.writeWAV([0, 0.1], sampleRate: 8_000, to: url)
            #expect(throws: BenchError.self) { try WAVReader.read(url) }
        }
    }

    @Test func manifestLinesDecode() async throws {
        try await withTempDir { dir in
            let url = dir.appendingPathComponent("manifest.jsonl")
            let text = """
            {"file": "en/035.wav", "language": "en", "voice": "Rishi", "reference": "Um, we wait.", "cleaned_reference": "We wait.", "kind": "filler"}

            {"file": "silence/en_silence_01.wav", "language": "en", "voice": "none (generated)", "reference": "", "kind": "silence"}
            """
            try text.write(to: url, atomically: true, encoding: .utf8)
            let clips = try Benchmark.loadManifest(url)
            #expect(clips.count == 2)
            #expect(clips[0].cleanedReference == "We wait.")
            #expect(clips[1].cleanedReference == nil)
            #expect(clips[1].reference == "")
        }
    }

    @Test func silenceCountsOnlyHallucinations() {
        let silence = BenchClip(file: "s.wav", language: "en", voice: nil, reference: "", cleanedReference: nil, kind: "silence")
        #expect(Benchmark.score(silence, hypothesis: "", audioSeconds: 2, seconds: [0.1]).hallucinated == false)
        #expect(Benchmark.score(silence, hypothesis: " you", audioSeconds: 2, seconds: [0.1]).hallucinated == true)
    }

    @Test func fillerClipsGetCleanupScores() {
        let filler = BenchClip(file: "f.wav", language: "en", voice: nil, reference: "Um, let's meet at two, no wait, three.",
                               cleanedReference: "Let's meet at three.", kind: "filler")
        let r = Benchmark.score(filler, hypothesis: "Um, let's meet at two, no wait, three.", audioSeconds: 4, seconds: [1])
        #expect(r.wer.errors == 0)
        #expect(r.cleanup != nil)
        #expect(r.cleanupOracle?.rate == 0)
        #expect(r.rtf == [0.25])
    }
}
