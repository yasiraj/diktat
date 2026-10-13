import Testing
@testable import DiktatCore

typealias Machine = HotkeyStateMachine
typealias Ev = HotkeyStateMachine.Event
typealias Act = HotkeyStateMachine.Action
typealias St = HotkeyStateMachine.State

// Key codes (NSEvent.keyCode) used by the scenarios.
let keyC: UInt16 = 8
let keyA: UInt16 = 0
let keyCmd: UInt16 = 55

// Timed input helpers. Each returns (time in seconds, event).
func dn(_ t: Double) -> (Double, Ev) { (t, .hotkeyDown) }
func up(_ t: Double) -> (Double, Ev) { (t, .hotkeyUp) }
func key(_ t: Double, _ code: UInt16) -> (Double, Ev) { (t, .otherKeyDown(code)) }
func esc(_ t: Double) -> (Double, Ev) { (t, .escape) }
func tick(_ t: Double) -> (Double, Ev) { (t, .tick) }
func done(_ t: Double) -> (Double, Ev) { (t, .processingFinished) }

struct Scenario: Sendable, CustomTestStringConvertible {
    let name: String
    let steps: [(Double, Ev)]
    let expect: [Act]
    var final: St? = nil
    var testDescription: String { name }
}

func play(_ steps: [(Double, Ev)], _ m: inout Machine) -> [Act] {
    var out: [Act] = []
    for (t, e) in steps { out += m.handle(e, at: t) }
    return out
}

let hotkeyScenarios: [Scenario] = [
    // Taps and push-to-talk
    Scenario(name: "01 single quick tap is discarded at window expiry",
             steps: [dn(0), up(0.10), tick(0.50)],
             expect: [.startRecording, .cancelRecording], final: .idle),
    Scenario(name: "02 hold 0.9 s is push-to-talk and transcribes on release",
             steps: [dn(0), up(0.9)],
             expect: [.startRecording, .showListening, .stopAndTranscribe], final: .processing),
    Scenario(name: "03 press of 0.26 s is a hold, not a tap",
             steps: [dn(0), up(0.26)],
             expect: [.startRecording, .showListening, .stopAndTranscribe], final: .processing),
    Scenario(name: "04 press of 0.24 s is still a tap",
             steps: [dn(0), up(0.24), tick(1.0)],
             expect: [.startRecording, .cancelRecording], final: .idle),
    Scenario(name: "05 short press at 0 then tap, tap latches hands-free",
             steps: [dn(0), up(0.10), dn(0.25), up(0.35)],
             expect: [.startRecording, .enterHandsFree], final: .latched(since: 0)),
    Scenario(name: "06 second press 0.34 s after release still latches",
             steps: [dn(0), up(0.10), dn(0.44), up(0.54)],
             expect: [.startRecording, .enterHandsFree], final: .latched(since: 0)),
    Scenario(name: "07 second press 0.46 s after release = two ignored taps",
             steps: [dn(0), up(0.10), dn(0.56), up(0.66), tick(1.2)],
             expect: [.startRecording, .cancelRecording, .startRecording, .cancelRecording], final: .idle),
    Scenario(name: "08 three slow taps are each ignored",
             steps: [dn(0), up(0.1), dn(1.0), up(1.1), dn(2.0), up(2.1), tick(3.0)],
             expect: [.startRecording, .cancelRecording, .startRecording, .cancelRecording,
                      .startRecording, .cancelRecording], final: .idle),
    Scenario(name: "09 double-tap then hold is push-to-talk continuation",
             steps: [dn(0), up(0.1), dn(0.2), tick(0.5), up(1.0)],
             expect: [.startRecording, .showListening, .stopAndTranscribe], final: .processing),
    Scenario(name: "10 triple tap = latch on 2nd tap, stop on 3rd",
             steps: [dn(0), up(0.1), dn(0.2), up(0.3), dn(0.4), up(0.5)],
             expect: [.startRecording, .enterHandsFree, .stopAndTranscribe], final: .processing),

    // Hands-free
    Scenario(name: "11 latched, single tap stops and transcribes",
             steps: [dn(0), up(0.1), dn(0.25), up(0.35), dn(2.0), up(2.1)],
             expect: [.startRecording, .enterHandsFree, .stopAndTranscribe], final: .processing),
    Scenario(name: "12 latched, Esc cancels; later release is ignored",
             steps: [dn(0), up(0.1), dn(0.25), up(0.35), esc(2.0), up(2.1)],
             expect: [.startRecording, .enterHandsFree, .cancelRecording], final: .idle),
    Scenario(name: "13 typing while hands-free does not cancel",
             steps: [dn(0), up(0.1), dn(0.25), up(0.35), key(2.0, keyA), key(2.2, 1), key(2.4, 36), key(2.6, keyCmd)],
             expect: [.startRecording, .enterHandsFree], final: .latched(since: 0)),
    Scenario(name: "14 ⌃C while hands-free is a shortcut, not a stop",
             steps: [dn(0), up(0.1), dn(0.25), up(0.35), dn(2.0), key(2.1, keyC), up(2.2)],
             expect: [.startRecording, .enterHandsFree], final: .latched(since: 0)),
    Scenario(name: "15 after ⌃C shortcut in hands-free, next tap still stops",
             steps: [dn(0), up(0.1), dn(0.25), up(0.35), dn(2.0), key(2.1, keyC), up(2.2), dn(3.0), up(3.1)],
             expect: [.startRecording, .enterHandsFree, .stopAndTranscribe], final: .processing),
    Scenario(name: "16 hands-free max length 600 s from recording start",
             steps: [dn(0), up(0.1), dn(0.2), up(0.3), tick(599.0), tick(600.5)],
             expect: [.startRecording, .enterHandsFree, .maxLengthReached, .stopAndTranscribe], final: .processing),
    Scenario(name: "17 hands-free max length fires even while the key is held",
             steps: [dn(0), up(0.1), dn(0.2), up(0.3), dn(599.9), up(601.0)],
             expect: [.startRecording, .enterHandsFree, .maxLengthReached, .stopAndTranscribe], final: .processing),

    // Push-to-talk cancels
    Scenario(name: "18 ⌃C during hold cancels push-to-talk",
             steps: [dn(0), key(0.5, keyC), up(0.9)],
             expect: [.startRecording, .showListening, .cancelRecording], final: .idle),
    Scenario(name: "19 ⌃C during the tap window cancels the pending tap",
             steps: [dn(0), up(0.1), key(0.2, keyC), tick(1.0)],
             expect: [.startRecording, .cancelRecording], final: .idle),
    Scenario(name: "20 Esc during push-to-talk cancels",
             steps: [dn(0), esc(0.5), up(0.9)],
             expect: [.startRecording, .showListening, .cancelRecording], final: .idle),
    Scenario(name: "21 Esc during the tap window cancels",
             steps: [dn(0), up(0.1), esc(0.2), tick(1.0)],
             expect: [.startRecording, .cancelRecording], final: .idle),
    Scenario(name: "22 push-to-talk max length 120 s",
             steps: [dn(0), tick(121.0)],
             expect: [.startRecording, .showListening, .maxLengthReached, .stopAndTranscribe], final: .processing),

    // Processing, idle noise, edge cases
    Scenario(name: "23 tap during processing is ignored",
             steps: [dn(0), up(0.1), dn(0.25), up(0.35), dn(2.0), up(2.1), dn(2.5), up(2.6), done(3.0)],
             expect: [.startRecording, .enterHandsFree, .stopAndTranscribe], final: .idle),
    Scenario(name: "24 after processing finishes, the next press records again",
             steps: [dn(0), up(0.1), dn(0.25), up(0.35), dn(2.0), up(2.1), done(3.0), dn(4.0), up(4.5)],
             expect: [.startRecording, .enterHandsFree, .stopAndTranscribe, .startRecording, .showListening, .stopAndTranscribe],
             final: .processing),
    Scenario(name: "25 Esc while processing does nothing",
             steps: [dn(1), up(1.6), esc(1.7)],
             expect: [.startRecording, .showListening, .stopAndTranscribe], final: .processing),
    Scenario(name: "26 stray release and Esc in idle do nothing",
             steps: [up(0), esc(0.5), tick(1.0)],
             expect: [], final: .idle),
    Scenario(name: "27 duplicate key-down while holding does not restart",
             steps: [dn(0), dn(0.05), up(0.9)],
             expect: [.startRecording, .showListening, .stopAndTranscribe], final: .processing),
    Scenario(name: "28 backwards timestamp is clamped (no negative hold)",
             steps: [dn(1.0), up(0.5), tick(2.0)],
             expect: [.startRecording, .cancelRecording], final: .idle),
    Scenario(name: "29 hands-free max while holding: stop, release ignored",
             steps: [dn(0), up(0.1), dn(0.2), up(0.3), dn(599.9), up(601.0)],
             expect: [.startRecording, .enterHandsFree, .maxLengthReached, .stopAndTranscribe], final: .processing),
    Scenario(name: "30 Esc in hands-free cancels even after a ⌃C shortcut",
             steps: [dn(0), up(0.1), dn(0.25), up(0.35), dn(2.0), key(2.1, keyC), up(2.2), esc(2.5)],
             expect: [.startRecording, .enterHandsFree, .cancelRecording], final: .idle),
]

@Suite struct HotkeyStateMachineTests {
    @Test("scripted gesture", arguments: hotkeyScenarios)
    func scenario(_ s: Scenario) {
        var m = Machine()
        let got = play(s.steps, &m)
        #expect(got == s.expect)
        if let f = s.final { #expect(m.state == f) }
    }

    @Test func holdConfirmDeadlineIsTapMax() {
        var m = Machine()
        _ = m.handle(.hotkeyDown, at: 0)
        #expect(m.nextDeadline == 0.25)
    }

    @Test func tapWindowDeadlineAndExpiry() {
        var m = Machine()
        _ = m.handle(.hotkeyDown, at: 0)
        _ = m.handle(.hotkeyUp, at: 0.10)
        #expect(abs(m.nextDeadline! - 0.45) < 1e-9)
        #expect(m.handle(.tick, at: 0.44).isEmpty)
        #expect(m.state == .tapWindow(since: 0, releasedAt: 0.10))
        #expect(m.handle(.tick, at: 0.46) == [.cancelRecording])
        #expect(m.state == .idle)
    }

    @Test func handsFreeMaxIsSixHundredSecondsFromStart() {
        var m = Machine()
        _ = play([dn(0), up(0.1), dn(0.2), up(0.3)], &m)
        #expect(m.nextDeadline == 600)
    }

    @Test func noDeadlineWhenIdleOrProcessing() {
        var m = Machine()
        #expect(m.nextDeadline == nil)
        _ = play([dn(0), up(0.9)], &m)
        #expect(m.state == .processing)
        #expect(m.nextDeadline == nil)
    }

    @Test func micOpenTracksState() {
        var m = Machine()
        #expect(!m.micOpen)
        _ = m.handle(.hotkeyDown, at: 0)
        #expect(m.micOpen)
        _ = m.handle(.hotkeyUp, at: 0.9)
        #expect(!m.micOpen)  // processing
    }

    @Test func customTapDurationIsHonoured() {
        var m = Machine(config: .init(tapMaxDuration: 0.1))
        #expect(play([dn(0), up(0.15)], &m) == [.startRecording, .showListening, .stopAndTranscribe])
    }

    /// Realistic key-up/key-down alternation with random gaps (boundaries and long jumps included).
    /// Invariants: start/stop pair strictly, mic state always matches micOpen, maxLength always stops.
    @Test func fuzzKeepsInvariants() {
        var rng = LCG(state: 0x2026_1013)
        let gaps: [Double] = [0, 0.02, 0.1, 0.2, 0.24, 0.25, 0.26, 0.3, 0.34, 0.35, 0.36, 0.5, 1.0, 4.0, 119.0, 121.0, 599.0, 601.0]
        var latches = 0, cancels = 0, maxStops = 0, processed = 0
        for seq in 0..<8000 {
            var m = Machine()
            var t = 0.0
            var held = false
            var mic = false
            for step in 0..<400 {
                t += gaps[rng.below(gaps.count)]
                let ev: Ev
                switch rng.below(100) {
                case 0..<30:
                    if held { ev = .hotkeyUp; held = false } else { ev = .hotkeyDown; held = true }
                case 30..<45: ev = .tick
                case 45..<55: ev = .otherKeyDown(UInt16(rng.below(120)))
                case 55..<60: ev = .escape
                case 60..<75: ev = .processingFinished
                default: ev = .tick
                }
                let acts = m.handle(ev, at: t)
                for (i, a) in acts.enumerated() {
                    switch a {
                    case .startRecording:
                        #expect(!mic, "double start (seq \(seq) step \(step))"); mic = true
                    case .stopAndTranscribe:
                        #expect(mic, "stop while mic closed (seq \(seq) step \(step))"); mic = false; processed += 1
                    case .cancelRecording:
                        #expect(mic, "cancel while mic closed (seq \(seq) step \(step))"); mic = false; cancels += 1
                    case .enterHandsFree, .showListening:
                        #expect(mic, "\(a) while mic closed (seq \(seq) step \(step))")
                    case .maxLengthReached:
                        #expect(mic && i + 1 < acts.count && acts[i + 1] == .stopAndTranscribe, "maxLength not followed by stop (seq \(seq))")
                        maxStops += 1
                    }
                    if a == .enterHandsFree { latches += 1 }
                }
                #expect(mic == m.micOpen, "mic desync (seq \(seq) step \(step)) state \(m.state)")
                if mic != m.micOpen { return }
            }
        }
        #expect(latches > 100 && cancels > 100 && processed > 100 && maxStops > 0,
                "fuzz must reach every path: latches \(latches) cancels \(cancels) stops \(processed) maxStops \(maxStops)")
    }
}

/// Deterministic LCG so fuzz failures reproduce.
struct LCG {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }
    mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
}
