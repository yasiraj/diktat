import Testing
@testable import DiktatCore

@Suite struct ContextTests {
    @Test(arguments: [
        ("AXTextField", "AXSecureTextField", true),   // what AppKit and browsers report for password fields
        ("AXSecureTextField", "", true),
        ("AXTextField", "", false),
        ("AXTextArea", "", false),
        ("AXTextField", "AXSearchField", false),
        ("", "", false),
    ])
    func secureFieldDetection(_ role: String, _ subrole: String, _ expected: Bool) {
        #expect(ContextReader.isSecureField(role: role, subrole: subrole) == expected)
    }

    @Test func cursorInTheMiddle() {
        let (b, a) = ContextReader.surroundingText(of: "Hello world", cursor: 5)
        #expect(b == "Hello")
        #expect(a == " world")
    }

    @Test func missingCursorMeansEnd() {
        let (b, a) = ContextReader.surroundingText(of: "Hello", cursor: nil)
        #expect(b == "Hello")
        #expect(a == "")
    }

    @Test func selectionIsExcludedFromBothSides() {
        let (b, a) = ContextReader.surroundingText(of: "abcdefgh", cursor: 2, selectionLength: 3)
        #expect(b == "ab")
        #expect(a == "fgh")
    }

    @Test func outOfRangeInputIsClamped() {
        #expect(ContextReader.surroundingText(of: "abc", cursor: 99, selectionLength: 5) == ("abc", ""))
        #expect(ContextReader.surroundingText(of: "abc", cursor: -4, selectionLength: -1) == ("", "abc"))
        #expect(ContextReader.surroundingText(of: "", cursor: 0) == ("", ""))
    }

    @Test func limitsAre800BeforeAnd200After() {
        let text = String(repeating: "a", count: 1000) + String(repeating: "b", count: 1000)
        let (b, a) = ContextReader.surroundingText(of: text, cursor: 1000)
        #expect(b.count == ContextReader.beforeLimit)
        #expect(a.count == ContextReader.afterLimit)
        #expect(b.allSatisfy { $0 == "a" } && a.allSatisfy { $0 == "b" })
    }

    // Regression: cutting at a fixed UTF-16 offset used to split an emoji in half and leave U+FFFD.
    @Test func doesNotSplitAnEmojiAtTheStartOfTheBeforeWindow() {
        let text = "x" + "😀" + String(repeating: "y", count: 799)
        let (b, _) = ContextReader.surroundingText(of: text, cursor: text.utf16.count)
        #expect(!b.contains("\u{FFFD}"))
        #expect(b.hasPrefix("😀"))
    }

    @Test func doesNotSplitAnEmojiAtTheEndOfTheAfterWindow() {
        let text = "ab" + String(repeating: "x", count: 199) + "😀zz"
        let (_, a) = ContextReader.surroundingText(of: text, cursor: 2)
        #expect(!a.contains("\u{FFFD}"))
        #expect(a == String(repeating: "x", count: 199))
    }
}
