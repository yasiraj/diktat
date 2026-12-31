import Foundation

/// Runs a `SpeechEngine` over a labelled manifest and reports WER/CER per language and kind, hallucinations
/// on silence, cleanup quality on filler clips, and latency (wall time and real-time factor).
/// Needs whisper-cli and the models, so the tests never run it. Driven by the `DiktatBench` executable.
public enum Benchmark {
    static let usage = """
    usage: DiktatBench --corpus <dir> [--manifest <file>] [--engine cli] [--language en|no|all]
                       [--kinds normal,short,long,technical,filler,silence] [--prompt-file <file>]
                       [--threads N] [--runs N] [--app-path <vocabulary.txt>] [--out <dir>]

      --corpus       directory the manifest's file paths are relative to
      --manifest     JSON lines (default: <corpus>/manifest.jsonl)
      --engine       engine name from the registry in Sources/DiktatBench/main.swift
      --prompt-file  text passed to the engine as its initial prompt (default: none)
      --threads      whisper threads (default: the app's setting)
      --runs         timed runs per clip; latency pools all runs, accuracy uses the first (default: 1)
      --app-path     score what the app would insert: corrector (with this dictionary) and rule cleanup
      --out          writes report.md and results.json into this directory
    """

    public static func main(arguments: [String], engines: [String: (Int) -> any SpeechEngine]) async -> Int32 {
        do {
            if arguments.contains("-h") || arguments.contains("--help") {
                print(usage)
                return 0
            }
            return try await run(try Options.parse(arguments), engines: engines)
        } catch BenchError.usage(let message) {
            FileHandle.standardError.write(Data("DiktatBench: \(message)\n\n\(usage)\n".utf8))
            return 2
        } catch {
            FileHandle.standardError.write(Data("DiktatBench: \(error.localizedDescription)\n".utf8))
            return 1
        }
    }

    // MARK: Run

    static func run(_ o: Options, engines: [String: (Int) -> any SpeechEngine]) async throws -> Int32 {
        guard let corpus = o.corpus else { throw BenchError.usage("--corpus is required") }
        guard let makeEngine = engines[o.engine] else {
            throw BenchError.usage("unknown engine '\(o.engine)'; available: \(engines.keys.sorted().joined(separator: ", "))")
        }
        let threads = o.threads ?? WhisperCLIEngine.defaultThreads
        let engine = makeEngine(threads)
        let prompt = try o.promptFile.map {
            try String(contentsOf: $0, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        } ?? ""
        let manifest = o.manifest ?? corpus.appendingPathComponent("manifest.jsonl")
        let clips = try loadManifest(manifest).filter { clip in
            (o.language == "all" || clip.language == o.language) && (o.kinds?.contains(clip.kind) ?? true)
        }
        guard !clips.isEmpty else { throw BenchError.usage("no clips match --language and --kinds") }
        // As in the app, models are loaded before the first dictation, so latency is steady-state.
        for language in Set(clips.map(\.language)) { await engine.prewarm(language: language) }

        let dictionary = try o.dictionary.map { Vocabulary.parseEntries(try String(contentsOf: $0, encoding: .utf8)) }
        var results: [ClipResult] = []
        for (n, clip) in clips.enumerated() {
            let samples = try WAVReader.read(corpus.appendingPathComponent(clip.file))
            var seconds: [Double] = [], hypothesis = ""
            for pass in 0..<o.runs {
                let start = Date()
                let text = try await engine.transcribe(samples: samples, language: clip.language, prompt: prompt)
                seconds.append(Date().timeIntervalSince(start))
                if pass == 0 { hypothesis = text }
            }
            if let dictionary {
                hypothesis = RuleCleaner.clean(VocabularyCorrector.correct(hypothesis, entries: dictionary), context: ScreenContext())
            }
            let result = score(clip, hypothesis: hypothesis, audioSeconds: Double(samples.count) / 16_000, seconds: seconds)
            results.append(result)
            progress("[\(n + 1)/\(clips.count)] \(clip.file)  WER \(percent(result.wer.rate))  \(String(format: "%.2f", seconds[0])) s")
        }

        let report = BenchReport(
            date: ISO8601DateFormatter().string(from: Date()), engine: o.engine, threads: threads, runs: o.runs,
            manifest: manifest.path, prompt: prompt,
            host: "\(ProcessInfo.processInfo.operatingSystemVersionString), \(ProcessInfo.processInfo.activeProcessorCount) cores",
            clips: results)
        print(markdown(report, includeClips: false))
        for s in report.byLanguage { print("\(s.name): \(s.wer.errors) word errors of \(s.wer.ref)") }
        if let out = o.out {
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            try markdown(report, includeClips: true).write(to: out.appendingPathComponent("report.md"), atomically: true, encoding: .utf8)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(report).write(to: out.appendingPathComponent("results.json"))
            progress("wrote \(out.appendingPathComponent("report.md").path) and results.json")
        }
        return 0
    }

    /// Scores one clip. Silence has no reference words, so it counts only toward the hallucination rate.
    static func score(_ clip: BenchClip, hypothesis: String, audioSeconds: Double, seconds: [Double]) -> ClipResult {
        var result = ClipResult(clip: clip, hypothesis: hypothesis, audioSeconds: audioSeconds, seconds: seconds)
        if clip.kind == "silence" {
            result.hallucinated = !hypothesis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return result
        }
        result.wer = TextMetrics.wer(hypothesis: hypothesis, reference: clip.reference)
        result.cer = TextMetrics.cer(hypothesis: hypothesis, reference: clip.reference)
        if clip.kind == "filler", let expected = clip.cleanedReference {
            let context = ScreenContext()
            let cleaned = RuleCleaner.clean(hypothesis, context: context)
            result.cleaned = cleaned
            result.cleanup = TextMetrics.wer(hypothesis: cleaned, reference: expected)
            // Cleanup run on the perfect transcript: the ceiling that ASR errors cannot exceed.
            result.cleanupOracle = TextMetrics.wer(hypothesis: RuleCleaner.clean(clip.reference, context: context), reference: expected)
        }
        return result
    }

    static func summary(_ name: String, _ clips: [ClipResult]) -> BenchSummary {
        let rtf = clips.flatMap(\.rtf), seconds = clips.flatMap(\.seconds)
        let silence = clips.filter { $0.hallucinated != nil }
        let cleanup = clips.compactMap(\.cleanup), oracle = clips.compactMap(\.cleanupOracle)
        return BenchSummary(
            name: name, clips: clips.count,
            wer: clips.map(\.wer).reduce(ErrorCount(), +),
            cer: clips.map(\.cer).reduce(ErrorCount(), +),
            rtfP50: TextMetrics.percentile(rtf, 0.5), rtfP90: TextMetrics.percentile(rtf, 0.9),
            secondsP50: TextMetrics.percentile(seconds, 0.5), secondsP90: TextMetrics.percentile(seconds, 0.9),
            cleanup: cleanup.isEmpty ? nil : cleanup.reduce(ErrorCount(), +),
            cleanupOracle: oracle.isEmpty ? nil : oracle.reduce(ErrorCount(), +),
            silenceClips: silence.count,
            hallucinated: silence.filter { $0.hallucinated == true }.count)
    }

    // MARK: Manifest

    static func loadManifest(_ url: URL) throws -> [BenchClip] {
        let text = try String(contentsOf: url, encoding: .utf8)
        return try text.split(whereSeparator: \.isNewline).enumerated().compactMap { n, line in
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            do {
                return try JSONDecoder().decode(BenchClip.self, from: Data(line.utf8))
            } catch {
                throw BenchError.manifest("\(url.lastPathComponent) line \(n + 1): \(error.localizedDescription)")
            }
        }
    }

    // MARK: Reports

    static func markdown(_ r: BenchReport, includeClips: Bool) -> String {
        let audio = r.clips.reduce(0) { $0 + $1.audioSeconds }
        var out = """
        # Diktat benchmark

        - Date: \(r.date)
        - Engine: \(r.engine), threads \(r.threads), runs \(r.runs)
        - Manifest: \(r.manifest), \(r.clips.count) clips, \(String(format: "%.0f", audio)) s of audio
        - Prompt: \(r.prompt.isEmpty ? "none" : "\"\(r.prompt)\"")
        - Host: \(r.host)

        ## Overall
        \(table([r.overall]))
        ## By language
        \(table(r.byLanguage))
        ## By kind
        \(table(r.byKind))
        ## Language and kind
        \(table(r.byLanguageKind))
        """
        let cleanupRows = r.byKind.filter { $0.name == "filler" } + r.byLanguageKind.filter { $0.name.hasSuffix(" filler") }
        if !cleanupRows.isEmpty {
            out += """

            ## Cleanup on filler clips
            Cleanup WER is against `cleaned_reference`. "From reference" runs RuleCleaner on the perfect transcript,
            so it is the ceiling that recognition errors cannot exceed.

            | Group | Clips | WER vs reference | Cleanup WER | Cleanup WER from reference |
            |---|---|---|---|---|
            """
            for s in cleanupRows {
                out += "\n| \(s.name) | \(s.clips) | \(percent(s.wer.rate)) | \(percent(s.cleanup?.rate)) | \(percent(s.cleanupOracle?.rate)) |"
            }
            out += "\n"
        }
        if includeClips {
            out += """


            ## Clips

            | File | Lang | Kind | WER | CER | Output | Cleaned | Reference | Mean s | RTF |
            |---|---|---|---|---|---|---|---|---|---|
            """
            for c in r.clips {
                let mean = c.seconds.reduce(0, +) / Double(max(c.seconds.count, 1))
                let rtf = c.audioSeconds > 0 ? mean / c.audioSeconds : 0
                out += "\n| \(c.file) | \(c.language) | \(c.kind) | \(percent(c.wer.rate)) | \(percent(c.cer.rate)) | "
                    + "\(cell(c.hypothesis)) | \(cell(c.cleaned ?? "")) | \(cell(c.reference)) | "
                    + "\(String(format: "%.2f", mean)) | \(String(format: "%.2f", rtf)) |"
            }
        }
        return out + "\n"
    }

    static func table(_ rows: [BenchSummary]) -> String {
        var out = """
        | Group | Clips | WER | CER | RTF p50 | RTF p90 | Latency p50 | Latency p90 | Hallucinated |
        |---|---|---|---|---|---|---|---|---|
        """
        for s in rows {
            let silence = s.silenceClips == 0 ? "–" : "\(s.hallucinated)/\(s.silenceClips)"
            out += "\n| \(s.name) | \(s.clips) | \(percent(s.wer.rate)) | \(percent(s.cer.rate)) | "
                + "\(String(format: "%.3f", s.rtfP50)) | \(String(format: "%.3f", s.rtfP90)) | "
                + "\(String(format: "%.2f", s.secondsP50)) s | \(String(format: "%.2f", s.secondsP90)) s | \(silence) |"
        }
        return out + "\n"
    }

    static func percent(_ rate: Double?) -> String {
        rate.map { String(format: "%.1f%%", $0 * 100) } ?? "–"
    }

    private static func cell(_ s: String) -> String {
        s.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ")
    }

    private static func progress(_ line: String) {
        FileHandle.standardError.write(Data((line + "\n").utf8))
    }
}

// MARK: - Types

struct Options {
    var corpus: URL?
    var manifest: URL?
    var engine = "cli"
    var language = "all"
    var kinds: Set<String>?
    var promptFile: URL?
    var threads: Int?
    var runs = 1
    var dictionary: URL?
    var out: URL?

    static func parse(_ args: [String]) throws -> Options {
        var o = Options()
        var i = 0
        func value() throws -> String {
            i += 1
            guard i < args.count else { throw BenchError.usage("missing value after \(args[i - 1])") }
            return args[i]
        }
        func int(_ s: String, _ flag: String) throws -> Int {
            guard let n = Int(s), n > 0 else { throw BenchError.usage("\(flag) needs a positive number") }
            return n
        }
        while i < args.count {
            switch args[i] {
            case "--corpus": o.corpus = URL(fileURLWithPath: try value(), isDirectory: true)
            case "--manifest": o.manifest = URL(fileURLWithPath: try value())
            case "--engine": o.engine = try value()
            case "--language":
                o.language = try value()
                guard ["en", "no", "all"].contains(o.language) else { throw BenchError.usage("--language is en, no or all") }
            case "--kinds": o.kinds = Set(try value().split(separator: ",").map(String.init))
            case "--prompt-file": o.promptFile = URL(fileURLWithPath: try value())
            case "--threads": o.threads = try int(try value(), "--threads")
            case "--runs": o.runs = try int(try value(), "--runs")
            case "--app-path": o.dictionary = URL(fileURLWithPath: try value())
            case "--out": o.out = URL(fileURLWithPath: try value(), isDirectory: true)
            default: throw BenchError.usage("unknown argument \(args[i])")
            }
            i += 1
        }
        return o
    }
}

enum BenchError: LocalizedError {
    case usage(String)
    case manifest(String)

    var errorDescription: String? {
        switch self {
        case .usage(let m), .manifest(let m): m
        }
    }
}

/// One line of a manifest. `cleaned_reference` is only set for filler clips.
struct BenchClip: Codable, Sendable {
    let file: String
    let language: String
    let voice: String?
    let reference: String
    let cleanedReference: String?
    let kind: String

    enum CodingKeys: String, CodingKey {
        case file, language, voice, reference, kind
        case cleanedReference = "cleaned_reference"
    }
}

struct ClipResult: Codable {
    let file, language, kind, reference, hypothesis: String
    let audioSeconds: Double
    /// Wall time of each timed run, including WAV writing and the whisper-cli process, as the app pays it.
    let seconds: [Double]
    var wer = ErrorCount()
    var cer = ErrorCount()
    /// Filler clips: RuleCleaner output for the hypothesis, and its WER against `cleaned_reference`.
    var cleaned: String?
    var cleanup: ErrorCount?
    var cleanupOracle: ErrorCount?
    /// Silence clips: true when the engine returned any text.
    var hallucinated: Bool?

    init(clip: BenchClip, hypothesis: String, audioSeconds: Double, seconds: [Double]) {
        file = clip.file
        language = clip.language
        kind = clip.kind
        reference = clip.reference
        self.hypothesis = hypothesis
        self.audioSeconds = audioSeconds
        self.seconds = seconds
    }

    var rtf: [Double] { seconds.map { audioSeconds > 0 ? $0 / audioSeconds : 0 } }
}

struct BenchSummary: Codable {
    let name: String
    let clips: Int
    let wer: ErrorCount
    let cer: ErrorCount
    let rtfP50, rtfP90: Double
    let secondsP50, secondsP90: Double
    let cleanup: ErrorCount?
    let cleanupOracle: ErrorCount?
    let silenceClips: Int
    let hallucinated: Int
}

struct BenchReport: Codable {
    let date, engine: String
    let threads, runs: Int
    let manifest, prompt, host: String
    let clips: [ClipResult]
    let overall: BenchSummary
    let byLanguage, byKind, byLanguageKind: [BenchSummary]

    init(date: String, engine: String, threads: Int, runs: Int, manifest: String, prompt: String, host: String,
         clips: [ClipResult]) {
        self.date = date
        self.engine = engine
        self.threads = threads
        self.runs = runs
        self.manifest = manifest
        self.prompt = prompt
        self.host = host
        self.clips = clips
        overall = Benchmark.summary("all", clips)
        let languages = Set(clips.map(\.language)).sorted(), kinds = Set(clips.map(\.kind)).sorted()
        byLanguage = languages.map { l in Benchmark.summary(l, clips.filter { $0.language == l }) }
        byKind = kinds.map { k in Benchmark.summary(k, clips.filter { $0.kind == k }) }
        byLanguageKind = languages.flatMap { l in
            kinds.compactMap { k in
                let group = clips.filter { $0.language == l && $0.kind == k }
                return group.isEmpty ? nil : Benchmark.summary("\(l) \(k)", group)
            }
        }
    }
}
