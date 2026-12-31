import Testing
@testable import DiktatCore

struct CleanerCase: Sendable, CustomTestStringConvertible {
    let name: String
    let input: String
    let before: String
    let after: String
    let expected: String

    init(_ name: String, _ input: String, before: String = "", after: String = "", expected: String) {
        self.name = name
        self.input = input
        self.before = before
        self.after = after
        self.expected = expected
    }

    var testDescription: String { name }
    var context: ScreenContext {
        var ctx = ScreenContext()
        ctx.before = before
        ctx.after = after
        return ctx
    }
}

let portedCleanerCases: [CleanerCase] = [
    // Fillers
    CleanerCase("NB filler at start", "eh jeg tror det er bra", expected: "Jeg tror det er bra"),
    CleanerCase("NB filler with comma pair", "Hei, øhm jeg lurer på noe", expected: "Hei, jeg lurer på noe"),
    CleanerCase("trailing filler turns into period", "vi drar hjem, øh.", expected: "Vi drar hjem."),
    CleanerCase("only fillers gives empty", "øh, ehm.", expected: ""),
    CleanerCase("EN fillers and 'you know' set off by commas",
         "um, I think, uh, we should, you know, go now", expected: "I think we should go now"),
    CleanerCase("'you know' without commas is kept", "you know what I mean", expected: "You know what I mean"),
    CleanerCase("'er' is an English filler in English", "so, er, the meeting is at three",
         expected: "So, the meeting is at three"),
    CleanerCase("'er' is a real word in Norwegian", "det er bra, er det ikke?", expected: "Det er bra, er det ikke?"),

    // Stutters
    CleanerCase("NB stutter", "jeg jeg tror det er fint", expected: "Jeg tror det er fint"),
    CleanerCase("EN stutter", "the the cat sat down", expected: "The cat sat down"),
    CleanerCase("allow-listed doubles survive", "I had had enough and that that is fine",
         expected: "I had had enough and that that is fine"),
    CleanerCase("digits are never collapsed", "tallet 10 10 er stort", expected: "Tallet 10 10 er stort"),

    // Self-corrections
    CleanerCase("NB correction (spec example)", "Vi møtes på tirsdag nei jeg mener onsdag klokka to.",
         expected: "Vi møtes på onsdag klokka to."),
    CleanerCase("same, cursor mid-sentence lowercases", "Vi møtes på tirsdag nei jeg mener onsdag klokka to.",
         before: "Vi har tenkt å", expected: "vi møtes på onsdag klokka to."),
    CleanerCase("EN anchored correction (spec example)", "send it to Tom no wait to Anna",
         expected: "Send it to Anna"),
    CleanerCase("strong marker with nothing after is kept", "send it to Tom no wait", expected: "Send it to Tom no wait"),
    CleanerCase("short slot replacement", "ring Tom nei jeg mener Anna", expected: "Ring Anna"),
    CleanerCase("strong marker at start with no partner is kept", "nei jeg mener vi drar i morgen", expected: "Nei jeg mener vi drar i morgen"),
    CleanerCase("EN anchor from earlier in sentence", "the food was good no wait the drinks were great",
         expected: "The drinks were great"),
    CleanerCase("weak marker as correction", "vi møtes på tirsdag, jeg mener onsdag", expected: "Vi møtes på onsdag"),
    CleanerCase("weak 'I mean' anchored correction", "I went to Oslo, I mean to Bergen.", expected: "I went to Bergen."),
    CleanerCase("weak 'I mean' as plain speech is kept", "it was nice, I mean the food was great",
         expected: "It was nice, I mean the food was great"),
    CleanerCase("'jeg mener' as plain speech is kept", "Jeg mener at vi bør dra", expected: "Jeg mener at vi bør dra"),
    CleanerCase("'eller nei' question is kept", "Vil du ha kaffe eller nei?", expected: "Vil du ha kaffe eller nei?"),

    // Casing and punctuation
    CleanerCase("sentence boundaries get capitals", "hei. jeg heter yasir! hva med deg?",
         expected: "Hei. Jeg heter yasir! Hva med deg?"),
    CleanerCase("cursor after newline counts as sentence start", "jeg tror", before: "Hei\n", expected: "Jeg tror"),
    CleanerCase("mid-sentence lowercases, keeps period when nothing follows", "Det er bra.",
         before: "Jeg tror at", expected: "det er bra."),
    CleanerCase("mid-sentence drops period when text follows", "Det er bra.",
         before: "Jeg tror at", after: " er fint", expected: "det er bra"),
    CleanerCase("proper noun seen before cursor keeps capital", "Anna kommer snart.",
         before: "Vi møter Anna på", expected: "Anna kommer snart."),
    CleanerCase("ALL-CAPS kept mid-sentence", "NASA sendte", before: "Vi kjøpte", expected: "NASA sendte"),
    CleanerCase("spacing and punctuation tidy", "hei ,  jeg  tror.,  det er bra", expected: "Hei, jeg tror. Det er bra"),
    CleanerCase("numbers and dates untouched", "Vi betalte 3,5 millioner kr den 12. mai.",
         expected: "Vi betalte 3,5 millioner kr den 12. mai."),
    CleanerCase("emoji passes through", "jeg elsker dette 😍 virkelig", expected: "Jeg elsker dette 😍 virkelig"),

    // Edge cases
    CleanerCase("empty string", "", expected: ""),
    CleanerCase("whitespace only", "   ", expected: ""),
    CleanerCase("correction marker with nothing else is kept", "nei jeg mener", expected: "Nei jeg mener"),
]

@Suite struct RuleCleanerTests {
    private func check(_ c: CleanerCase) {
        #expect(RuleCleaner.clean(c.input, context: c.context) == c.expected)
    }

    @Test("ported cases", arguments: portedCleanerCases) func ported(_ c: CleanerCase) { check(c) }
    @Test("fillers", arguments: fillerCases) func fillers(_ c: CleanerCase) { check(c) }
    @Test("stutters and restarts", arguments: stutterCases) func stutters(_ c: CleanerCase) { check(c) }
    @Test("self-corrections", arguments: correctionCases) func corrections(_ c: CleanerCase) { check(c) }
    @Test("casing", arguments: casingCases) func casing(_ c: CleanerCase) { check(c) }
    @Test("punctuation and spacing", arguments: punctuationCases) func punctuation(_ c: CleanerCase) { check(c) }
    @Test("edge cases", arguments: edgeCases) func edges(_ c: CleanerCase) { check(c) }
    @Test("meaning is never changed", arguments: safetyCases) func safety(_ c: CleanerCase) { check(c) }

    @Test("cleaning twice changes nothing more",
          arguments: portedCleanerCases + fillerCases + stutterCases + casingCases + punctuationCases + safetyCases)
    func idempotentOnOutput(_ c: CleanerCase) {
        let once = RuleCleaner.clean(c.input, context: c.context)
        // Second pass with the output now before the cursor would change casing; compare with the same context.
        #expect(RuleCleaner.clean(once, context: c.context) == once)
    }

    @Test func realisticDictationIsFast() {
        var ctx = ScreenContext()
        ctx.before = "Hei Anna, takk for sist."
        let sample = "eh jeg tror vi møtes på tirsdag nei jeg mener onsdag klokka to, um, og så ringer jeg deg you know, ok"
        let start = ContinuousClock.now
        for _ in 0..<200 { _ = RuleCleaner.clean(sample, context: ctx) }
        let perCall = (ContinuousClock.now - start) / 200
        #expect(perCall < .milliseconds(50), "debug build, generous bound: \(perCall)")
    }
}
