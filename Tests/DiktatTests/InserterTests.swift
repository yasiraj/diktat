import Testing
@testable import DiktatCore

/// In-memory pasteboard that behaves like NSPasteboard where it matters: every write bumps changeCount.
final class FakePasteboard: Pasteboarding {
    private(set) var changeCount = 0
    private var stored: [ClipItem] = []
    var failNextWrite = false

    init(_ items: [ClipItem] = []) { stored = items }

    func items() -> [ClipItem] { stored }

    func replace(with items: [ClipItem]) -> Bool {
        changeCount += 1
        if failNextWrite { failNextWrite = false; stored = []; return false }
        stored = items
        return true
    }

    /// Another app (or the user) copies something.
    func userCopies(_ text: String) { _ = replace(with: [["public.utf8-plain-text": Data(text.utf8)]]) }

    var plainText: String? {
        stored.first?["public.utf8-plain-text"].map { String(decoding: $0, as: UTF8.self) }
    }
}

@MainActor
final class Harness {
    let pb: FakePasteboard
    let inserter: PasteboardInserter
    private(set) var pastes = 0
    private(set) var scheduled: [(delay: TimeInterval, work: @MainActor () -> Void)] = []
    /// Clipboard content at the moment ⌘V was posted (what the target app would read).
    private(set) var seenAtPaste: [[ClipItem]] = []

    init(_ items: [ClipItem] = [], trusted: Bool = true) {
        let pb = FakePasteboard(items)
        self.pb = pb
        var h: Harness?
        inserter = PasteboardInserter(
            pasteboard: pb, restoreDelay: 1.0, isTrusted: { trusted },
            sendPaste: { MainActor.assumeIsolated { h?.pastes += 1; h?.seenAtPaste.append(pb.items()) } },
            schedule: { d, w in MainActor.assumeIsolated { h?.scheduled.append((d, w)) } })
        h = self
    }

    func fireAll() { let all = scheduled; scheduled = []; all.forEach { $0.work() } }
}

private let rich: [ClipItem] = [
    ["public.utf8-plain-text": Data("old".utf8), "public.html": Data("<b>old</b>".utf8), "com.example.custom": Data([1, 2, 3, 0, 255])],
    ["public.png": Data([0x89, 0x50, 0x4E, 0x47])],
]

@MainActor @Suite struct InserterTests {
    @Test func pastesTextWithTransientMarkerThenRestoresEveryItemAndType() {
        let h = Harness(rich)
        h.inserter.insert("Hei på deg 😀")

        #expect(h.pastes == 1)
        #expect(h.pb.items().count == 1)
        #expect(h.pb.plainText == "Hei på deg 😀")
        #expect(h.pb.items()[0][PasteboardInserter.transientType] != nil)
        #expect(h.seenAtPaste.first?.first?["public.utf8-plain-text"] == Data("Hei på deg 😀".utf8))

        h.fireAll()
        #expect(h.pb.items() == rich)
    }

    @Test func restoreWaitsForTheConfiguredDelay() {
        let h = Harness(rich)
        h.inserter.insert("x")
        #expect(h.scheduled.count == 1)
        #expect(h.scheduled[0].delay == h.inserter.restoreDelay)
        #expect(h.pb.plainText == "x")  // nothing restored until the timer fires
    }

    @Test func emptyClipboardEndsEmpty() {
        let h = Harness([])
        h.inserter.insert("x")
        h.fireAll()
        #expect(h.pb.items().isEmpty)
    }

    @Test func clipboardChangedByTheUserIsNotOverwritten() {
        let h = Harness(rich)
        h.inserter.insert("x")
        h.pb.userCopies("new copy")
        h.fireAll()
        #expect(h.pb.plainText == "new copy")
    }

    @Test func backToBackInsertsRestoreTheOriginalClipboardNotTheFirstDictation() {
        let h = Harness(rich)
        h.inserter.insert("first")
        h.inserter.insert("second")
        #expect(h.pastes == 2)
        h.fireAll()
        #expect(h.pb.items() == rich)
    }

    @Test func userCopyBetweenInsertsIsWhatGetsRestored() {
        let h = Harness(rich)
        h.inserter.insert("first")
        h.pb.userCopies("mine")
        h.inserter.insert("second")
        h.fireAll()
        #expect(h.pb.plainText == "mine")
    }

    @Test func failedWriteRestoresAndDoesNotPaste() {
        let h = Harness(rich)
        h.pb.failNextWrite = true
        h.inserter.insert("x")
        #expect(h.pastes == 0)
        #expect(h.pb.items() == rich)
        #expect(h.scheduled.isEmpty)
    }

    @Test func copyToClipboardCancelsAPendingRestore() {
        let h = Harness(rich)
        h.inserter.insert("x")
        h.inserter.copyToClipboard("keep me")
        h.fireAll()
        #expect(h.pb.plainText == "keep me")
        #expect(h.pb.items()[0][PasteboardInserter.transientType] == nil)
    }

    @Test(arguments: [true, false])
    func canInsertFollowsAccessibilityTrust(_ trusted: Bool) {
        #expect(Harness(trusted: trusted).inserter.canInsert == trusted)
    }
}

struct FitCase: Sendable, CustomTestStringConvertible {
    let before: String, text: String, expected: String
    init(_ before: String, _ text: String, _ expected: String) { self.before = before; self.text = text; self.expected = expected }
    var testDescription: String { "«\(before)» + «\(text)»" }
}

@Suite struct FitToCursorTests {
    @Test(arguments: [
        FitCase("Hei", "verden", " verden"),
        FitCase("Hei ", "verden", "verden"),
        FitCase("Hei\n", "verden", "verden"),
        FitCase("", "verden", "verden"),
        FitCase("Hei", "", ""),
        FitCase("Hei", ", og så", ", og så"),
        FitCase("Hei", ".", "."),
        FitCase("(", "tekst", "tekst"),
        FitCase("sagt \"", "tekst", "tekst"),
        FitCase("«", "tekst", "tekst"),
        FitCase("a/", "b", "b"),
        FitCase("well-", "known", "known"),
        FitCase("slutt.", "Neste", " Neste"),
        FitCase("emoji 😀", "text", " text"),
        FitCase("tekst", ")", ")"),
    ])
    func fit(_ c: FitCase) {
        var ctx = ScreenContext()
        ctx.before = c.before
        #expect(Inserter.fitToCursor(c.text, context: ctx) == c.expected)
    }
}
