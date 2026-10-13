import Testing
@testable import DiktatCore

struct OutputCase: Sendable, CustomTestStringConvertible {
    let name: String
    let raw: String
    let expected: String
    init(_ name: String, _ raw: String, _ expected: String) { self.name = name; self.raw = raw; self.expected = expected }
    var testDescription: String { name }
}

let whisperOutputCases: [OutputCase] = [
    OutputCase("plain line", "Hello world\n", "Hello world"),
    OutputCase("trims and joins lines with a space", "  Hello \n  world  \n\n", "Hello world"),
    OutputCase("drops bracket annotations", "[BLANK_AUDIO]\nHei der\n", "Hei der"),
    OutputCase("drops parenthesis annotations", "(music)\nHei der\n(applause)", "Hei der"),
    OutputCase("only annotations gives empty", "[BLANK_AUDIO]\n(silence)\n", ""),
    OutputCase("empty output", "", ""),
    OutputCase("whitespace only", " \n\t\n ", ""),
    OutputCase("inline brackets are kept", "Se [1] og (2) her", "Se [1] og (2) her"),
    OutputCase("line starting but not ending with a bracket is kept", "[note] fortsetter her", "[note] fortsetter her"),
    OutputCase("CRLF line endings", "Hei\r\nder\r\n", "Hei der"),
    OutputCase("norwegian letters survive", "Blåbærsyltetøy på øyeblikket\n", "Blåbærsyltetøy på øyeblikket"),
    OutputCase("emoji survives", "Dette er bra 😍\n", "Dette er bra 😍"),
    OutputCase("hallucination: credit line", "Teksting av Nicolai Winther\n", ""),
    OutputCase("hallucination: credit after annotation", "[MUSIC]\nUndertekster av NRK\n", ""),
    OutputCase("hallucination: subtitles by", "Subtitles by the Amara.org community", ""),
    OutputCase("hallucination: thanks for watching", "Thanks for watching!\n", ""),
    OutputCase("hallucination: thank you for watching", "Thank you for watching.", ""),
    OutputCase("hallucination: takk for at du så på", "Takk for at du så på!\n", ""),
    OutputCase("hallucination: takk for meg alone", "Takk for meg.", ""),
    OutputCase("short real sign-off is kept", "Takk for meg, vi ses", "Takk for meg, vi ses"),
    OutputCase("hallucination match is case-insensitive", "THANKS FOR WATCHING", ""),
    // A real dictation that merely starts like a sign-off must survive (it used to be blanked).
    OutputCase("sign-off prefix in a real sentence is kept",
               "Takk for meg, det var en fin dag og vi sees snart", "Takk for meg, det var en fin dag og vi sees snart"),
    OutputCase("credit words later in the text are kept", "Jeg leste teksting av filmen", "Jeg leste teksting av filmen"),
    // Output with no letters or digits is not speech (seen on silence: "..").
    OutputCase("punctuation only is dropped", "..", ""),
    OutputCase("dashes only are dropped", "- - -", ""),
    OutputCase("digits are speech", "42", "42"),
    // Whisper sometimes ends a sound annotation with a period.
    OutputCase("annotation with trailing period is dropped", "(sizzling).", ""),
    OutputCase("bracket annotation with trailing period is dropped", "Hei der\n[Music].", "Hei der"),
]

@Suite struct WhisperOutputTests {
    @Test("clean", arguments: whisperOutputCases)
    func clean(_ c: OutputCase) {
        #expect(WhisperOutput.clean(c.raw) == c.expected)
    }

    @Test(arguments: ["[x]", "(x)", "[BLANK_AUDIO]", "(speaking in foreign language)"])
    func annotations(_ line: String) { #expect(WhisperOutput.isAnnotation(line)) }

    @Test(arguments: ["x", "[x", "x]", "(x", "a [x]", ""])
    func notAnnotations(_ line: String) { #expect(!WhisperOutput.isAnnotation(line)) }
}

@Suite struct ModelPathTests {
    private let dir = URL(fileURLWithPath: "/nonexistent/models", isDirectory: true)

    @Test func norwegianUsesNbModel() {
        #expect(Transcriber.model(for: "no", in: dir).lastPathComponent == "ggml-nb-whisper-small-q5_0.bin")
    }

    @Test(arguments: ["en", "auto", "", "sv"])
    func everythingElseUsesMultilingual(_ lang: String) {
        #expect(Transcriber.model(for: lang, in: dir).lastPathComponent == "ggml-small-q5_1.bin")
    }

    @Test func modelsLiveInTheGivenDirectory() {
        #expect(Transcriber.model(for: "en", in: dir).deletingLastPathComponent().path == dir.path)
    }

    @Test func installedNeedsBothModels() async throws {
        try await withTempDir { tmp in
            #expect(!Transcriber.modelsInstalled(in: tmp))
            try Data().write(to: tmp.appendingPathComponent(Transcriber.norwegianModelName))
            #expect(!Transcriber.modelsInstalled(in: tmp))
            try Data().write(to: tmp.appendingPathComponent(Transcriber.multilingualModelName))
            #expect(Transcriber.modelsInstalled(in: tmp))
        }
    }
}

@Suite struct VocabularyParseTests {
    @Test func skipsBlankAndCommentLines() {
        #expect(Vocabulary.parse("Diktat\n\n# note\n  Velga  \n") == ["Diktat", "Velga"])
    }

    @Test func capsAtSixtyWords() {
        let text = (1...100).map { "w\($0)" }.joined(separator: "\n")
        let words = Vocabulary.parse(text)
        #expect(words.count == 60)
        #expect(words.last == "w60")
    }

    @Test func emptyText() { #expect(Vocabulary.parse("").isEmpty) }
}
