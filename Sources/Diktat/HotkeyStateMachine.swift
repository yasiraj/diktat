import Foundation

/// Hotkey gesture state machine for Diktat: push-to-talk, double-tap hands-free latch, cancel rules.
///
/// Pure value type. No AppKit, no clock, no I/O. The caller supplies monotonic times in seconds,
/// performs the returned actions, and calls `handle(.tick, at:)` when `nextDeadline` has passed.
/// Deadlines are always applied before the incoming event, so ordering is deterministic.
///
/// Caller contract:
/// - `.startRecording` opens the mic. `.stopAndTranscribe` and `.cancelRecording` close it.
/// - After `.stopAndTranscribe`, send `.processingFinished` when transcription ends, including
///   when the audio is discarded (too short or silent). Hotkey input is ignored until then.
/// - Map keyCode 53 (Esc) to `.escape`. Map any other key-down, or a non-hotkey modifier joining
///   a held hotkey (e.g. ⌃⌘), to `.otherKeyDown(keyCode)`.
struct HotkeyStateMachine {

    struct Config: Equatable, Sendable {
        /// A press released before this is a tap. A press that lasts this long is a hold (push-to-talk).
        var tapMaxDuration: TimeInterval = 0.25
        /// After a short tap is released, the next press must start within this window to count as a double-tap.
        var doubleTapWindow: TimeInterval = 0.35
        /// Push-to-talk auto-stop, measured from recording start (matches the existing 120 s guard).
        var maxPushToTalk: TimeInterval = 120
        /// Hands-free auto-stop, measured from recording start.
        var maxHandsFree: TimeInterval = 600
    }

    enum Event: Equatable, Sendable {
        case hotkeyDown
        case hotkeyUp
        /// Any other key-down or modifier joining the held hotkey. Carries the NSEvent keyCode.
        case otherKeyDown(UInt16)
        case escape
        /// No input. Only lets deadlines fire.
        case tick
        /// Transcription finished, or the audio was discarded without transcribing.
        case processingFinished
    }

    enum Action: Equatable, Sendable {
        /// Open the mic. Emitted on every fresh press, including presses that may turn out to be taps.
        case startRecording
        /// Hold passed the tap limit. Show the listening pill and play the start sound.
        /// Silent taps never trigger this, so stray taps leave no visible trace.
        case showListening
        /// Double-tap completed. Recording stays on. Show the hands-free indicator.
        case enterHandsFree
        /// Close the mic and transcribe what was captured.
        case stopAndTranscribe
        /// Close the mic and discard the audio.
        case cancelRecording
        /// Emitted just before `.stopAndTranscribe` when a max length is reached.
        case maxLengthReached
    }

    enum State: Equatable, Sendable {
        case idle
        /// Hotkey is down and the mic is open. `afterTap` marks the second press of a double-tap.
        case pressing(pressedAt: TimeInterval, since: TimeInterval, afterTap: Bool, confirmed: Bool)
        /// A short tap was released. The mic stays open while we wait for a second tap.
        case tapWindow(since: TimeInterval, releasedAt: TimeInterval)
        /// Hands-free. Recording continues with the hotkey up.
        case latched(since: TimeInterval)
        /// Hotkey pressed while hands-free. Release stops. Another key means shortcut, not stop.
        case latchedPress(pressedAt: TimeInterval, since: TimeInterval)
        /// Transcription in flight. Hotkey and Esc input is ignored.
        case processing
    }

    let config: Config
    private(set) var state: State = .idle
    private var clock: TimeInterval = 0

    init(config: Config = Config()) {
        self.config = config
    }

    /// True while the mic should be open (the app can use this to assert its own recorder state).
    var micOpen: Bool {
        switch state {
        case .idle, .processing: false
        default: true
        }
    }

    /// Next time at which a `.tick` is needed for a timer to fire. Nil when nothing is pending.
    var nextDeadline: TimeInterval? { nextTimeout()?.at }

    /// Feed one input at time `time` (seconds, monotonic). Times that go backwards are clamped.
    mutating func handle(_ event: Event, at time: TimeInterval) -> [Action] {
        let now = max(time, clock)
        clock = now
        let fired = advance(to: now)
        guard case .tick = event else { return fired + step(event, at: now) }
        return fired
    }

    // MARK: Timers

    private enum Timeout { case confirmHold, doubleTapExpired, maxLength }

    private func nextTimeout() -> (at: TimeInterval, kind: Timeout)? {
        switch state {
        case .idle, .processing:
            return nil
        case let .pressing(pressedAt, since, _, confirmed):
            let maxAt = since + config.maxPushToTalk
            if confirmed { return (maxAt, .maxLength) }
            let confirmAt = pressedAt + config.tapMaxDuration
            return confirmAt <= maxAt ? (confirmAt, .confirmHold) : (maxAt, .maxLength)
        case let .tapWindow(_, releasedAt):
            return (releasedAt + config.doubleTapWindow, .doubleTapExpired)
        case let .latched(since), let .latchedPress(_, since):
            return (since + config.maxHandsFree, .maxLength)
        }
    }

    private mutating func advance(to now: TimeInterval) -> [Action] {
        var out: [Action] = []
        while let next = nextTimeout(), next.at <= now {
            out += fire(next.kind)
        }
        return out
    }

    private mutating func fire(_ kind: Timeout) -> [Action] {
        switch (kind, state) {
        case let (.confirmHold, .pressing(pressedAt, since, afterTap, _)):
            state = .pressing(pressedAt: pressedAt, since: since, afterTap: afterTap, confirmed: true)
            return [.showListening]
        case (.doubleTapExpired, .tapWindow):
            state = .idle
            return [.cancelRecording]
        case (.maxLength, .pressing), (.maxLength, .latched), (.maxLength, .latchedPress):
            state = .processing
            return [.maxLengthReached, .stopAndTranscribe]
        default:
            return []
        }
    }

    // MARK: Transitions

    private mutating func step(_ event: Event, at now: TimeInterval) -> [Action] {
        switch state {
        case .idle:
            guard case .hotkeyDown = event else { return [] }
            state = .pressing(pressedAt: now, since: now, afterTap: false, confirmed: false)
            return [.startRecording]

        case let .pressing(pressedAt, since, afterTap, _):
            switch event {
            case .hotkeyUp:
                if now - pressedAt < config.tapMaxDuration {
                    if afterTap {
                        state = .latched(since: since)
                        return [.enterHandsFree]
                    }
                    state = .tapWindow(since: since, releasedAt: now)
                    return []
                }
                // Hold, or a long second press: push-to-talk ends here.
                state = .processing
                return [.stopAndTranscribe]
            case .otherKeyDown, .escape:
                // ⌃C-style shortcut or Esc while holding: discard.
                state = .idle
                return [.cancelRecording]
            default:
                return []
            }

        case let .tapWindow(since, _):
            switch event {
            case .hotkeyDown:
                state = .pressing(pressedAt: now, since: since, afterTap: true, confirmed: false)
                return []
            case .otherKeyDown, .escape:
                state = .idle
                return [.cancelRecording]
            default:
                return []
            }

        case let .latched(since):
            switch event {
            case .hotkeyDown:
                state = .latchedPress(pressedAt: now, since: since)
                return []
            case .escape:
                state = .idle
                return [.cancelRecording]
            default:
                // Typing and clicking do not affect hands-free.
                return []
            }

        case let .latchedPress(_, since):
            switch event {
            case .hotkeyUp:
                state = .processing
                return [.stopAndTranscribe]
            case .otherKeyDown:
                // ⌃C while hands-free: a shortcut, not a stop. Return to hands-free.
                state = .latched(since: since)
                return []
            case .escape:
                state = .idle
                return [.cancelRecording]
            default:
                return []
            }

        case .processing:
            if case .processingFinished = event { state = .idle }
            return []
        }
    }
}
