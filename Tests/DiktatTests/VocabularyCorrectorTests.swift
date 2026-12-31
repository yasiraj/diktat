import Testing
@testable import DiktatCore

private let sampleList: [Vocabulary.Entry] = ["Diktat", "Velga", "Jonas", "Github", "Vercel", "Claude", "Codex",
                                            "OpenAI", "Anthropic", "X"].map { Vocabulary.Entry(word: $0) }

struct Fix: Sendable, CustomTestStringConvertible {
    let input: String
    let expected: String
    init(_ input: String, _ expected: String) { (self.input, self.expected) = (input, expected) }
    var testDescription: String { input }
}

private let corrected: [Fix] = [
    // Case and spacing
    Fix("push it to git hub", "push it to Github"),
    Fix("ask open ai and anthropic", "ask OpenAI and Anthropic"),
    Fix("velga and jonas", "Velga and Jonas"),
    Fix("scroll my x feed", "scroll my X feed"),
    // Built-in mishearings
    Fix("the gitup issue tracker", "the Github issue tracker"),
    Fix("My backup lives on Git up.", "My backup lives on Github."),
    Fix("Ask claud about it.", "Ask Claude about it."),
    Fix("use Cloud Opus 9 for this", "use Claude Opus 9 for this"),
    Fix("open it in Cloud Code", "open it in Claude Code"),
    Fix("update our Cloud MD", "update our Claude MD"),
    Fix("try cloud sonnet", "try Claude Sonnet"),
    Fix("use sonnet 9 and opus 9", "use Sonnet 9 and Opus 9"),
    Fix("start three sub agents", "start three subagents"),
    Fix("Sub agents are fast", "Subagents are fast"),
    // Sounds the same
    Fix("deploy to Versel today", "deploy to Vercel today"),
    Fix("the Antropic docs", "the Anthropic docs"),
    Fix("meet Yonas at Welga", "meet Jonas at Velga"),
    // Possessives, punctuation, line breaks
    Fix("github's page, (vercel) and \"codex\"!", "Github's page, (Vercel) and \"Codex\"!"),
    Fix("velgas nettside er på vercel’s servere", "Velgas nettside er på Vercel’s servere"),
    Fix("claude\n  codex", "Claude\n  Codex"),
]

private let parakeetMishearings: [Fix] = [
    Fix("ask CloudOpus to check", "ask Claude Opus to check"),
    Fix("open Cloudcode now", "open Claude Code now"),
    Fix("I think cloud code can do it", "I think Claude Code can do it"),
    Fix("ask Codex, then run it in cloud code", "ask Codex, then run it in Claude Code"),
    Fix("Codecs and Claude agree", "Codex and Claude agree"),
    Fix("use Claude or Codecs", "use Claude or Codex"),
    Fix("deploy it to versa today", "deploy it to Vercel today"),
    Fix("it is hosted on Versa", "it is hosted on Vercel"),
    Fix("I want to re review it", "I want to review it"),
    Fix("wh what is th the plan", "what is the plan"),
    Fix("ask claude sonet", "ask Claude Sonnet"),
]

private let parakeetLookalikes: [String] = [
    "jeg skrev en sonett",
    "en sonet om våren",
    "our cloud code can scale",
    "Google cloud code can help",
    "the cloud code runs nightly",
    "audio codecs and Claude can compare them",
    "video codecs matter",
    "and vice versa",
    "he went to Versa",
    "deploy it and vice versa",
    "log in into the app",
    "it will be better",
    "I ate a apple",
    "re: review",
    "the PR process",
    "St Stephen",
    "add 4 cl clear rum",
]

@Suite struct ParakeetCorrectionTests {
    @Test(arguments: parakeetMishearings)
    func fixes(_ fix: Fix) { #expect(VocabularyCorrector.correct(fix.input, entries: sampleList) == fix.expected) }

    @Test(arguments: parakeetLookalikes)
    func leavesRealPhrasesAlone(_ text: String) { #expect(VocabularyCorrector.correct(text, entries: sampleList) == text) }
}

private let untouched: [String] = [
    "cloud computing is big",
    "I get up early",
    "store it in the cloud",
    "look at the cloud, Opus is out",
    "Google Cloud Code is a plugin",
    "the cloud code runs nightly",
    "a sonnet and a magnum opus",
    "it is a git, up to you",
    "git\nup",
    "vel ga det mening",
    "velge en farge, velg a",
    "jeg leste diktet og dikta videre",
    "jeg skrev et dikt at natten",
    "ya sir, right away",
    "please dictate the codes and codecs",
    "the clause in the contract",
    "2 x 4 planks and an x-ray",
    "see github.com/velga and @claude or .claude",
    "open, AI is here",
    "Blåbærsyltetøy på øya, æsj",
    "",
    "  ...  ",
]

@Suite struct VocabularyCorrectorTests {
    @Test(arguments: corrected) func fixes(_ f: Fix) {
        #expect(VocabularyCorrector.correct(f.input, entries: sampleList) == f.expected)
    }

    @Test(arguments: untouched) func leavesAlone(_ s: String) {
        #expect(VocabularyCorrector.correct(s, entries: sampleList) == s)
    }

    @Test func manualAliasesAndNorwegianLetters() {
        let entries = [Vocabulary.Entry(word: "GitHub", aliases: ["get hub"]),
                       Vocabulary.Entry(word: "Diktat", aliases: ["diktok"]),
                       Vocabulary.Entry(word: "Bjørnstad"), Vocabulary.Entry(word: "Kari Nordmann")]
        let out = VocabularyCorrector.correct("get hub, Diktok, bjørn stad og kari nordmanns", entries: entries)
        #expect(out == "GitHub, Diktat, Bjørnstad og Kari Nordmanns")
    }

    @Test func userSpellingWinsAndBuiltInWorksWithAnEmptyList() {
        #expect(VocabularyCorrector.correct("git hub", entries: []) == "GitHub")
        #expect(VocabularyCorrector.correct("gitup", entries: [.init(word: "Github")]) == "Github")
    }

    @Test func fastEnough() {
        let entries = (0..<50).map { Vocabulary.Entry(word: "Name\($0)son", aliases: ["nick \($0)"]) } + sampleList
        let text = Array(repeating: "we push git hub code with cloud opus to the server", count: 10).joined(separator: " ")
        // The fastest of many runs: the function's own cost, without the other suites running alongside.
        let clock = ContinuousClock()
        let best = (0..<50).map { _ in clock.measure { _ = VocabularyCorrector.correct(text, entries: entries) } }.min()!
        #expect(best < .milliseconds(5), "debug build: \(best)")
    }
}
