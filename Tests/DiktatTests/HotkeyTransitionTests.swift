import Testing
@testable import DiktatCore

/// Every state × every event, so no transition (hands-free ones included) is left to the scenarios alone.
struct Transition: Sendable, CustomTestStringConvertible {
    let from: String
    let setup: [(Double, Ev)]
    let event: Ev
    let at: Double
    let actions: [Act]
    let state: St
    var testDescription: String { "\(from) + \(event)" }
}

/// One origin state: how to reach it, when to poke it, and what each event must do.
private struct Origin {
    let name: String
    let setup: [(Double, Ev)]
    let at: Double
    let same: St          // state after an event that changes nothing
    let rows: [(Ev, [Act], St?)]   // nil state = unchanged

    var transitions: [Transition] {
        let all: [Ev] = [.hotkeyDown, .hotkeyUp, .otherKeyDown(keyC), .escape, .tick, .processingFinished]
        return all.map { ev in
            let row = rows.first { $0.0 == ev }
            return Transition(from: name, setup: setup, event: ev, at: at, actions: row?.1 ?? [], state: row?.2 ?? same)
        }
    }
}

private let origins: [Origin] = [
    Origin(name: "idle", setup: [], at: 10, same: .idle, rows: [
        (.hotkeyDown, [.startRecording], .pressing(pressedAt: 10, since: 10, afterTap: false, confirmed: false)),
    ]),
    Origin(name: "pressing (unconfirmed)", setup: [dn(0)], at: 0.05,
           same: .pressing(pressedAt: 0, since: 0, afterTap: false, confirmed: false), rows: [
        (.hotkeyUp, [], .tapWindow(since: 0, releasedAt: 0.05)),
        (.otherKeyDown(keyC), [.cancelRecording], .idle),
        (.escape, [.cancelRecording], .idle),
    ]),
    Origin(name: "pressing (confirmed hold)", setup: [dn(0), tick(0.3)], at: 0.4,
           same: .pressing(pressedAt: 0, since: 0, afterTap: false, confirmed: true), rows: [
        (.hotkeyUp, [.stopAndTranscribe], .processing),
        (.otherKeyDown(keyC), [.cancelRecording], .idle),
        (.escape, [.cancelRecording], .idle),
    ]),
    Origin(name: "pressing (second press of a double-tap)", setup: [dn(0), up(0.1), dn(0.2)], at: 0.25,
           same: .pressing(pressedAt: 0.2, since: 0, afterTap: true, confirmed: false), rows: [
        (.hotkeyUp, [.enterHandsFree], .latched(since: 0)),
        (.otherKeyDown(keyC), [.cancelRecording], .idle),
        (.escape, [.cancelRecording], .idle),
    ]),
    Origin(name: "tap window", setup: [dn(0), up(0.1)], at: 0.2,
           same: .tapWindow(since: 0, releasedAt: 0.1), rows: [
        (.hotkeyDown, [], .pressing(pressedAt: 0.2, since: 0, afterTap: true, confirmed: false)),
        (.otherKeyDown(keyC), [.cancelRecording], .idle),
        (.escape, [.cancelRecording], .idle),
    ]),
    Origin(name: "hands-free (latched)", setup: [dn(0), up(0.1), dn(0.2), up(0.3)], at: 1.0,
           same: .latched(since: 0), rows: [
        (.hotkeyDown, [], .latchedPress(pressedAt: 1.0, since: 0)),
        (.escape, [.cancelRecording], .idle),
    ]),
    Origin(name: "hands-free, hotkey pressed", setup: [dn(0), up(0.1), dn(0.2), up(0.3), dn(1.0)], at: 1.1,
           same: .latchedPress(pressedAt: 1.0, since: 0), rows: [
        (.hotkeyUp, [.stopAndTranscribe], .processing),
        (.otherKeyDown(keyC), [], .latched(since: 0)),
        (.escape, [.cancelRecording], .idle),
    ]),
    Origin(name: "processing", setup: [dn(0), up(0.9)], at: 1.0, same: .processing, rows: [
        (.processingFinished, [], .idle),
    ]),
]

let allTransitions: [Transition] = origins.flatMap(\.transitions)

@Suite struct HotkeyTransitionTests {
    @Test("transition table", arguments: allTransitions)
    func transition(_ t: Transition) {
        var m = Machine()
        _ = play(t.setup, &m)
        let actions = m.handle(t.event, at: t.at)
        #expect(actions == t.actions)
        #expect(m.state == t.state)
    }

    @Test func tableCoversEveryStateAndEvent() {
        #expect(allTransitions.count == 8 * 6)
    }

    @Test func holdTimerConfirmsOnlyOnce() {
        var m = Machine()
        _ = m.handle(.hotkeyDown, at: 0)
        #expect(m.handle(.tick, at: 0.3) == [.showListening])
        #expect(m.handle(.tick, at: 0.4).isEmpty)
    }

    @Test func tickAfterLongIdleGapAppliesDeadlinesInOrder() {
        // Confirm and max-length both due: listening first, then the forced stop.
        var m = Machine()
        _ = m.handle(.hotkeyDown, at: 0)
        #expect(m.handle(.tick, at: 500) == [.showListening, .maxLengthReached, .stopAndTranscribe])
        #expect(m.state == .processing)
    }

    @Test func pushToTalkMaxLengthCountsFromRecordingStart() {
        var m = Machine()
        _ = play([dn(0), up(0.1), dn(0.2)], &m)  // second press of a double-tap, still unconfirmed
        #expect(m.nextDeadline == 0.2 + 0.25)    // confirm timer of the second press
        _ = m.handle(.tick, at: 0.5)
        #expect(m.nextDeadline == 120)           // max measured from the first press
    }

    @Test func eventsAreIgnoredWhileProcessingUntilFinished() {
        var m = Machine()
        _ = play([dn(0), up(0.9)], &m)
        #expect(play([dn(1), up(1.1), esc(1.2), key(1.3, keyA), tick(5)], &m).isEmpty)
        #expect(m.state == .processing)
        _ = m.handle(.processingFinished, at: 6)
        #expect(m.handle(.hotkeyDown, at: 7) == [.startRecording])
    }
}
