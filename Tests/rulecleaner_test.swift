import Foundation

// Plain executable test harness for RuleCleaner (no XCTest needed).
// Build & run:
//   swiftc -parse-as-library -o /tmp/rctest Sources/Diktat/Context.swift Sources/Diktat/RuleCleaner.swift Tests/rulecleaner_test.swift && /tmp/rctest

@main
struct RuleCleanerTests {
    struct Case {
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
    }

    static let cases: [Case] = [
        // Fillers
        Case("NB filler at start", "eh jeg tror det er bra", expected: "Jeg tror det er bra"),
        Case("NB filler with comma pair", "Hei, øhm jeg lurer på noe", expected: "Hei, jeg lurer på noe"),
        Case("trailing filler turns into period", "vi drar hjem, øh.", expected: "Vi drar hjem."),
        Case("only fillers gives empty", "øh, ehm.", expected: ""),
        Case("EN fillers and 'you know' set off by commas",
             "um, I think, uh, we should, you know, go now", expected: "I think, we should, go now"),
        Case("'you know' without commas is kept", "you know what I mean", expected: "You know what I mean"),
        Case("'er' is an English filler in English", "so, er, the meeting is at three",
             expected: "So, the meeting is at three"),
        Case("'er' is a real word in Norwegian", "det er bra, er det ikke?", expected: "Det er bra, er det ikke?"),

        // Stutters
        Case("NB stutter", "jeg jeg tror det er fint", expected: "Jeg tror det er fint"),
        Case("EN stutter", "the the cat sat down", expected: "The cat sat down"),
        Case("allow-listed doubles survive", "I had had enough and that that is fine",
             expected: "I had had enough and that that is fine"),
        Case("digits are never collapsed", "tallet 10 10 er stort", expected: "Tallet 10 10 er stort"),

        // Self-corrections
        Case("NB correction (spec example)", "Vi møtes på tirsdag nei jeg mener onsdag klokka to.",
             expected: "Vi møtes på onsdag klokka to."),
        Case("same, cursor mid-sentence lowercases", "Vi møtes på tirsdag nei jeg mener onsdag klokka to.",
             before: "Vi har tenkt å", expected: "vi møtes på onsdag klokka to."),
        Case("EN anchored correction (spec example)", "send it to Tom no wait to Anna",
             expected: "Send it to Anna"),
        Case("strong marker with nothing after", "send it to Tom no wait", expected: "Send it to Tom"),
        Case("short slot replacement", "ring Tom nei jeg mener Anna", expected: "Ring Anna"),
        Case("strong marker at start with no partner", "nei jeg mener vi drar i morgen", expected: "Vi drar i morgen"),
        Case("EN anchor from earlier in sentence", "the food was good no wait the drinks were great",
             expected: "The drinks were great"),
        Case("weak marker as correction", "vi møtes på tirsdag, jeg mener onsdag", expected: "Vi møtes på onsdag"),
        Case("weak 'I mean' anchored correction", "I went to Oslo, I mean to Bergen.", expected: "I went to Bergen."),
        Case("weak 'I mean' as plain speech is kept", "it was nice, I mean the food was great",
             expected: "It was nice, I mean the food was great"),
        Case("'jeg mener' as plain speech is kept", "Jeg mener at vi bør dra", expected: "Jeg mener at vi bør dra"),
        Case("'eller nei' question is kept", "Vil du ha kaffe eller nei?", expected: "Vil du ha kaffe eller nei?"),

        // Casing and punctuation
        Case("sentence boundaries get capitals", "hei. jeg heter yasir! hva med deg?",
             expected: "Hei. Jeg heter yasir! Hva med deg?"),
        Case("cursor after newline counts as sentence start", "jeg tror", before: "Hei\n", expected: "Jeg tror"),
        Case("mid-sentence lowercases, keeps period when nothing follows", "Det er bra.",
             before: "Jeg tror at", expected: "det er bra."),
        Case("mid-sentence drops period when text follows", "Det er bra.",
             before: "Jeg tror at", after: " er fint", expected: "det er bra"),
        Case("proper noun seen before cursor keeps capital", "Anna kommer snart.",
             before: "Vi møter Anna på", expected: "Anna kommer snart."),
        Case("ALL-CAPS kept mid-sentence", "NASA sendte", before: "Vi kjøpte", expected: "NASA sendte"),
        Case("spacing and punctuation tidy", "hei ,  jeg  tror.,  det er bra", expected: "Hei, jeg tror. Det er bra"),
        Case("numbers and dates untouched", "Vi betalte 3,5 millioner kr den 12. mai.",
             expected: "Vi betalte 3,5 millioner kr den 12. mai."),
        Case("emoji passes through", "jeg elsker dette 😍 virkelig", expected: "Jeg elsker dette 😍 virkelig"),

        // Edge cases
        Case("empty string", "", expected: ""),
        Case("whitespace only", "   ", expected: ""),
        Case("correction marker with nothing else", "nei jeg mener", expected: ""),
    ]

    static func main() {
        var failures = 0
        for c in cases {
            var ctx = ScreenContext()
            ctx.before = c.before
            ctx.after = c.after
            let got = RuleCleaner.clean(c.input, context: ctx)
            if got != c.expected {
                failures += 1
                print("FAIL: \(c.name)")
                print("  input:    \(c.input)")
                print("  expected: \(c.expected)")
                print("  got:      \(got)")
            }
        }

        // Rough timing check on a realistic dictation (not a pass/fail gate).
        var ctx = ScreenContext()
        ctx.before = "Hei Anna, takk for sist."
        let sample = "eh jeg tror vi møtes på tirsdag nei jeg mener onsdag klokka to, um, og så ringer jeg deg you know, ok"
        let runs = 1000
        let t0 = Date()
        for _ in 0..<runs { _ = RuleCleaner.clean(sample, context: ctx) }
        let perCallMs = Date().timeIntervalSince(t0) / Double(runs) * 1000
        print(String(format: "timing: %.3f ms per call (debug build, %d runs)", perCallMs, runs))

        let passed = cases.count - failures
        print("\(passed)/\(cases.count) passed")
        exit(failures == 0 ? 0 : 1)
    }
}
