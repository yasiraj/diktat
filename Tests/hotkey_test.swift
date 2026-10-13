import Foundation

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

struct Scenario {
    let name: String
    let steps: [(Double, Ev)]
    let expect: [Act]
    var final: St? = nil
}

struct Report {
    var passed = 0
    var failures: [String] = []

    mutating func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        if ok {
            passed += 1
        } else {
            failures.append("\(name): \(detail())")
        }
    }
}

func play(_ steps: [(Double, Ev)], _ m: inout Machine) -> [Act] {
    var out: [Act] = []
    for (t, e) in steps {
        out += m.handle(e, at: t)
    }
    return out
}

func near(_ a: Double?, _ b: Double, tol: Double = 1e-9) -> Bool {
    guard let a else { return false }
    return abs(a - b) < tol
}

func scenarios() -> [Scenario] {
    [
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

@main
struct Harness {
    static func main() {
        var r = Report()

        // 1. Scripted scenarios: exact action sequence and final state.
        for s in scenarios() {
            var m = Machine()
            let got = play(s.steps, &m)
            r.check(s.name, got == s.expect, "expected \(s.expect) got \(got)")
            if let f = s.final {
                r.check(s.name + " (final state)", m.state == f, "expected \(f) got \(m.state)")
            }
        }

        // 2. Timing and deadline contract for the AppKit timer.
        var a = Machine()
        _ = a.handle(.hotkeyDown, at: 0)
        r.check("deadline: hold confirms at tapMax (0.25 s)", near(a.nextDeadline, 0.25), "\(String(describing: a.nextDeadline))")

        var b = Machine()
        _ = b.handle(.hotkeyDown, at: 0)
        _ = b.handle(.hotkeyUp, at: 0.10)
        r.check("deadline: tap window ends 0.35 s after release", near(b.nextDeadline, 0.45), "\(String(describing: b.nextDeadline))")
        let early = b.handle(.tick, at: 0.44)
        r.check("timing: no cancel before window ends", early.isEmpty && b.state == .tapWindow(since: 0, releasedAt: 0.10),
                "actions \(early) state \(b.state)")
        let late = b.handle(.tick, at: 0.46)
        r.check("timing: cancel fires once window ends", late == [.cancelRecording] && b.state == .idle, "actions \(late)")

        var c = Machine()
        _ = c.handle(.hotkeyDown, at: 0)
        _ = c.handle(.hotkeyUp, at: 0.1)
        _ = c.handle(.hotkeyDown, at: 0.2)
        _ = c.handle(.hotkeyUp, at: 0.3)
        r.check("deadline: hands-free max is 600 s from recording start", near(c.nextDeadline, 600), "\(String(describing: c.nextDeadline))")

        r.check("deadline: nil while idle", Machine().nextDeadline == nil)
        var d = Machine()
        _ = d.handle(.hotkeyDown, at: 0); _ = d.handle(.hotkeyUp, at: 0.9)
        r.check("deadline: nil while processing", d.nextDeadline == nil && d.state == .processing)
        r.check("micOpen tracks state", !Machine().micOpen && c.micOpen && !d.micOpen)

        // Config override: a 0.1 s tap limit turns a 0.15 s press into push-to-talk.
        var custom = Machine(config: .init(tapMaxDuration: 0.1))
        let customActs = play([dn(0), up(0.15)], &custom)
        r.check("config: custom tapMaxDuration honoured", customActs == [.startRecording, .showListening, .stopAndTranscribe],
                "got \(customActs)")

        // 3. Fuzz: realistic key-up/key-down alternation, random gaps incl. boundaries and long jumps.
        // Invariants: start/stop pair strictly, mic state always matches micOpen, maxLength always stops.
        var rng = LCG(state: 0x2026_1013)
        let gaps: [Double] = [0, 0.02, 0.1, 0.2, 0.24, 0.25, 0.26, 0.3, 0.34, 0.35, 0.36, 0.5, 1.0, 4.0, 119.0, 121.0, 599.0, 601.0]
        var latches = 0, cancels = 0, maxStops = 0, processed = 0, steps = 0
        var fuzzOK = true
        var fuzzDetail = ""
        seq: for seqIndex in 0..<8000 {
            var m = Machine()
            var t = 0.0
            var held = false
            var mic = false
            for stepIndex in 0..<400 {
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
                steps += 1
                for (i, a) in acts.enumerated() {
                    switch a {
                    case .startRecording:
                        if mic { fuzzOK = false; fuzzDetail = "double start (seq \(seqIndex) step \(stepIndex))" }
                        mic = true
                    case .stopAndTranscribe:
                        if !mic { fuzzOK = false; fuzzDetail = "stop while mic closed (seq \(seqIndex) step \(stepIndex))" }
                        mic = false; processed += 1
                    case .cancelRecording:
                        if !mic { fuzzOK = false; fuzzDetail = "cancel while mic closed (seq \(seqIndex) step \(stepIndex))" }
                        mic = false; cancels += 1
                    case .enterHandsFree, .showListening:
                        if !mic { fuzzOK = false; fuzzDetail = "\(a) while mic closed (seq \(seqIndex) step \(stepIndex))" }
                    case .maxLengthReached:
                        if !mic || i + 1 >= acts.count || acts[i + 1] != .stopAndTranscribe {
                            fuzzOK = false; fuzzDetail = "maxLength not followed by stop (seq \(seqIndex))"
                        }
                        maxStops += 1
                    }
                    if a == .enterHandsFree { latches += 1 }
                }
                if mic != m.micOpen { fuzzOK = false; fuzzDetail = "mic desync (seq \(seqIndex) step \(stepIndex)) state \(m.state)" }
                if !fuzzOK { break seq }
            }
        }
        r.check("fuzz invariants hold over \(steps) steps", fuzzOK, fuzzDetail)
        r.check("fuzz reaches latch, cancel, stop and max-length paths",
                latches > 100 && cancels > 100 && processed > 100 && maxStops > 0,
                "latches \(latches) cancels \(cancels) stops \(processed) maxStops \(maxStops)")

        // 4. Report
        print("Diktat hands-free state machine: \(r.passed) checks passed, \(r.failures.count) failed")
        for f in r.failures { print("FAIL \(f)") }
        if !r.failures.isEmpty { exit(1) }
    }
}
