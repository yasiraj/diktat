import Testing
@testable import DiktatCore

@Suite struct HotkeyEnumTests {
    @Test func everyHotkeyHasKeyCodesTitleAndSymbol() {
        for k in Hotkey.allCases {
            #expect(!k.keyCodes.isEmpty)
            #expect(!k.title.isEmpty && !k.symbol.isEmpty)
        }
    }

    @Test func controlAcceptsLeftAndRight() { #expect(Hotkey.control.keyCodes == [59, 62]) }

    @Test func keyCodesDoNotOverlapBetweenHotkeys() {
        let all = Hotkey.allCases.flatMap { Array($0.keyCodes) }
        #expect(Set(all).count == all.count)
    }

    @Test func rawValuesRoundTripForSettings() {
        for k in Hotkey.allCases { #expect(Hotkey(rawValue: k.rawValue) == k) }
        #expect(Hotkey(rawValue: "nonsense") == nil)
    }
}

@MainActor @Suite struct BarGeometryTests {
    private let screen = NSRect(x: 0, y: 25, width: 1600, height: 875)  // visible frame under the menu bar

    @Test(arguments: BarSlot.allCases)
    func theBarSitsFlushAgainstItsEdgeInsideTheScreen(_ slot: BarSlot) {
        let origin = PillController.origin(for: slot, in: screen)
        let panel = NSRect(origin: origin, size: PillController.size)
        let bar = PillController.barRect(slot.idleSize, slot: slot, panelFrame: panel)
        #expect(screen.contains(bar), "\(slot): \(bar)")
        switch slot.column {
        case .left: #expect(bar.minX == screen.minX)
        case .right: #expect(bar.maxX == screen.maxX)
        case .center: #expect(abs(bar.midX - screen.midX) < 0.5)
        }
        switch slot.row {
        case .bottom: #expect(bar.minY == screen.minY + (slot.column == .center ? 0 : PillController.cornerGap))
        case .top: #expect(bar.maxY == screen.maxY - PillController.cornerGap)
        case .middle: #expect(abs(bar.midY - screen.midY) < 0.5)
        }
    }

    @Test(arguments: BarSlot.allCases)
    func droppingOnAGhostPicksThatSlot(_ slot: BarSlot) {
        let ghost = SlotOverlayWindow.ghostRect(for: slot, in: screen)
        #expect(PillController.nearestSlot(to: NSPoint(x: ghost.midX, y: ghost.midY), in: screen) == slot)
    }

    @Test func slotsAreDistinctAndTitled() {
        #expect(Set(BarSlot.allCases.map(\.title)).count == BarSlot.allCases.count)
        #expect(BarSlot.allCases.count == 7)
    }

    @Test func restingTabIsUprightOnSidesAndFlatAtTheBottom() {
        #expect(BarSlot.bottom.idleSize.width > BarSlot.bottom.idleSize.height)
        #expect(BarSlot.left.idleSize.height > BarSlot.left.idleSize.width)
        #expect(BarSlot.topRight.flatEdges == .trailing)
        #expect(BarSlot.bottom.flatEdges == .bottom)
    }
}

@Suite struct WaveformLevelTests {
    @Test func silenceIsZeroAndLoudIsOne() {
        #expect(DiktatModel.level(forRMS: 0) == 0)
        #expect(DiktatModel.level(forRMS: 1) == 1)
    }

    @Test func monotonicBetweenTheFloorAndCeiling() {
        let levels = [0.0005, 0.002, 0.01, 0.05, 0.2].map { DiktatModel.level(forRMS: Float($0)) }
        #expect(levels == levels.sorted())
        #expect(levels.first! < levels.last!)
    }

    @Test func minusThirtyThreeDecibelsIsHalfway() {
        // (−33 + 52) / 38 = 0.5
        #expect(abs(DiktatModel.level(forRMS: Float(pow(10.0, -33.0 / 20))) - 0.5) < 0.01)
    }
}

@Suite struct HistoryStatsTests {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private let now = Date(timeIntervalSince1970: 1_800_000_000 + 12 * 3600)  // noon UTC

    private func entry(_ text: String, daysAgo: Int, audio: Double = 6, total: Double = 3) -> HistoryEntry {
        HistoryEntry(time: now.addingTimeInterval(-Double(daysAgo) * 86_400), app: "", raw: text, text: text,
                     audioSec: audio, totalSec: total, language: "en")
    }

    private func stats(_ e: [HistoryEntry]) -> HistoryStats { HistoryStats(entries: e, now: now, calendar: cal) }

    @Test func emptyHistoryIsAllZero() {
        let s = stats([])
        #expect(s.totalWords == 0 && s.wordsPerMinute == 0 && s.minutesSaved == 0 && s.streakDays == 0)
    }

    @Test func wordsAndSpeed() {
        let s = stats([entry("one two three four five six", daysAgo: 0, audio: 6), entry("seven eight", daysAgo: 0, audio: 6)])
        #expect(s.totalWords == 8)
        #expect(s.wordsPerMinute == 40)   // 8 words in 12 s
    }

    @Test func timeSavedNeverGoesNegative() {
        #expect(stats([entry("hi", daysAgo: 0, audio: 60, total: 60)]).minutesSaved == 0)
        let long = String(repeating: "word ", count: 400)
        #expect(stats([entry(long, daysAgo: 0, audio: 60, total: 10)]).minutesSaved == 8)  // 10 min typing − 1.17 min
    }

    @Test func streakCountsConsecutiveDaysEndingToday() {
        #expect(stats([entry("a", daysAgo: 0), entry("b", daysAgo: 1), entry("c", daysAgo: 2), entry("d", daysAgo: 4)]).streakDays == 3)
    }

    @Test func streakSurvivesUntilYouMissTwoDays() {
        #expect(stats([entry("a", daysAgo: 1), entry("b", daysAgo: 2)]).streakDays == 2)
        #expect(stats([entry("a", daysAgo: 2), entry("b", daysAgo: 3)]).streakDays == 0)
    }

    @Test func severalEntriesOnOneDayCountOnce() {
        #expect(stats([entry("a", daysAgo: 0), entry("b", daysAgo: 0), entry("c", daysAgo: 1)]).streakDays == 2)
    }
}

@Suite struct CleanerSanitizeTests {
    private let raw = "hei der"

    @Test(arguments: [
        ("«Hei der»", "Hei der"),
        ("\"Hei der\"", "Hei der"),
        ("“Hei der”", "Hei der"),
        ("  Hei der \n", "Hei der"),
        ("Hei der", "Hei der"),
        ("«Hei der", "«Hei der"),
        ("\"", "\""),
    ])
    func stripsWrappingQuotes(_ out: String, _ expected: String) {
        #expect(Cleaner.sanitize(out, raw: raw) == expected)
    }

    @Test(arguments: ["", "   ", "«»", "\"\"", " « » "])
    func emptyResultFallsBackToTheTranscript(_ out: String) {
        #expect(Cleaner.sanitize(out, raw: raw) == raw)
    }

    @Test func aBalloonedAnswerFallsBackToTheTranscript() {
        let answer = String(repeating: "Her er svaret på spørsmålet ditt. ", count: 5)
        #expect(Cleaner.sanitize(answer, raw: raw) == raw)
    }

    @Test func aModestRewriteIsAccepted() {
        #expect(Cleaner.sanitize("Hei, der!", raw: raw) == "Hei, der!")
    }
}
