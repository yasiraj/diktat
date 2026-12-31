import Foundation

/// What the dictation session is doing, as the floating bar shows it. `idle` also covers "mic open, but it
/// was only a tap so far" (the mic opens on every press so no words are clipped).
enum DictationState: Equatable {
    case idle, listening, handsFree, processing, inserted
    case failed(DictationFailure)

    var isFailed: Bool { if case .failed = self { true } else { false } }

    var pill: PillState {
        switch self {
        case .idle: .idle
        case .listening: .listening
        case .handsFree: .handsFree
        case .processing: .processing
        case .inserted: .done
        case .failed: .failed
        }
    }
}

enum DictationFailure: Equatable {
    /// A password field had focus when recording would start: nothing is recorded.
    case secureField
    /// A password field had focus when recording ended: the text went to the clipboard, not into the field.
    case secureFieldAtStop
    /// No Accessibility permission, so ⌘V can't be sent: the text is on the clipboard.
    case accessibilityMissing
    /// Only ever a notice (no ✕ on the bar): the recording simply never started.
    case microphone(String)
    case transcription(String)

    /// The message shown to the user, if this failure needs one.
    var notice: String? {
        switch self {
        case .secureField, .secureFieldAtStop: nil
        case .accessibilityMissing:
            "Diktat needs Accessibility permission to type. The text is on your clipboard — press ⌘V.\n\nFix: System Settings → Privacy & Security → Accessibility → turn Diktat on."
        case .microphone(let m): "Microphone error: \(m)"
        case .transcription(let m): m
        }
    }
}

/// What the controller tells the app around it (menu bar, bar, notices, hotkey machine).
enum DictationEvent: Equatable {
    case state(DictationState)
    case notice(String)
    /// The recording can't go on; the hotkey machine should treat it like Esc.
    case abortGesture
    /// Processing is over (or nothing was processed): the hotkey works again.
    case finished
    case historyChanged
}

struct DictationSettings: Equatable {
    var language: String
    var aiCleanup: Bool
    var vocabulary: [String]
}

protocol AudioRecording: AnyObject {
    var onLevel: ((Float) -> Void)? { get set }
    /// Starts off the main thread; `completion` runs on the main queue with an error if it failed.
    func startAsync(_ completion: @escaping (Error?) -> Void)
    /// Stops and returns the captured samples.
    func stop() -> [Float]
    /// Stops when the audio won't be used.
    func discard()
}

extension AudioRecording {
    func discard() { _ = stop() }
}

extension Recorder: AudioRecording {}

typealias MainScheduler = (TimeInterval, @escaping @MainActor () -> Void) -> Void

let mainAfter: MainScheduler = { delay, work in
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated(work) }
}

struct DictationDependencies {
    var recorder: AudioRecording
    var engine: any SpeechEngine
    var context: ContextProviding
    var inserter: TextInserting
    var saveHistory: (HistoryRecord) -> Void
    var settings: () -> DictationSettings
    /// Optional Apple Intelligence pass; only called when the setting is on.
    var aiClean: (String, ScreenContext) async -> String = { await Cleaner.clean($0, context: $1) }
    var now: () -> Date = Date.init
    var schedule: MainScheduler = mainAfter
    /// How long ✓ / ✕ stay on the bar.
    var flashDuration: TimeInterval = 0.9
    /// Presses shorter than this, or quieter than `minLevel`, are discarded without transcribing.
    var minDuration: TimeInterval = 0.35
    var minLevel: Float = 0.001  // the engines have their own gates; speech at -24 dB is about 0.0011
}

/// One dictation at a time: record → transcribe → clean → insert. Driven by the hotkey gestures
/// (`begin`, `showListening`, `enterHandsFree`, `stop`, `cancel`); everything the rest of the app needs to
/// react to comes out as `DictationEvent`s. No UI or hotkey code in here, so the whole flow is testable.
@MainActor
final class DictationController {
    var onEvent: (DictationEvent) -> Void = { _ in }
    private(set) var state: DictationState = .idle
    /// Main-thread view of "the mic was asked to record" (the recorder itself starts on a background queue).
    private(set) var micOn = false
    /// The transcription task of the last `stop()`; tests await it.
    private(set) var pipeline: Task<Void, Never>?

    private let deps: DictationDependencies
    private var context = ScreenContext()
    private var pressedAt = Date()

    init(_ deps: DictationDependencies) { self.deps = deps }

    // MARK: Gestures

    /// Mic opens on every press. Returns false if nothing was started (password field).
    @discardableResult
    func begin() -> Bool {
        let t = deps.now()
        context = deps.context.capture()
        Log.dictation.info("context app=\(self.context.bundleID, privacy: .public) before=\(self.context.before.count)ch secure=\(self.context.isSecure) took=\(Int(self.deps.now().timeIntervalSince(t) * 1000))ms")
        if context.isSecure {
            flash(.failed(.secureField))
            onEvent(.abortGesture)
            return false
        }
        pressedAt = deps.now()
        micOn = true
        deps.recorder.startAsync { [weak self] error in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let error {
                    // A notice only: the bar shows nothing for a recording that never started.
                    if let message = DictationFailure.microphone(error.localizedDescription).notice { self.onEvent(.notice(message)) }
                    self.onEvent(.abortGesture)
                    return
                }
                Log.dictation.info("recording started (\(Int(self.deps.now().timeIntervalSince(self.pressedAt) * 1000)) ms)")
            }
        }
        return true
    }

    func showListening() {
        set(.listening)
        warmUpEngine()
    }

    func enterHandsFree() {
        Log.dictation.info("hands-free on")
        set(.handsFree)
        warmUpEngine()
    }

    /// The user is about to talk for a few seconds: free time to get an idle model ready. Not done on the bare
    /// key press, so a ⌃-shortcut or a stray tap doesn't page a few hundred MB back in.
    private func warmUpEngine() {
        guard micOn else { return }
        let engine = deps.engine
        let language = deps.settings().language
        Task.detached(priority: .userInitiated) { await engine.warmUp(language: language) }
    }

    /// Esc, a ⌃-shortcut, a lone tap, or a password field → discard the recording.
    func cancel() {
        guard micOn else { if !state.isFailed { set(.idle) }; return }
        micOn = false
        Log.dictation.notice("cancelled")
        deps.recorder.discard()
        if !state.isFailed { set(.idle) }
    }

    /// Stop recording and run the pipeline on what was captured.
    func stop() {
        guard micOn else { onEvent(.finished); return }
        micOn = false
        let wasHandsFree = state == .handsFree
        // Measured before stop(), which can wait ~100 ms for the last audio.
        let held = deps.now().timeIntervalSince(pressedAt)
        let samples = deps.recorder.stop()
        let level = Recorder.rms(samples)
        Log.dictation.notice("recording stopped held=\(String(format: "%.2f", held))s samples=\(samples.count) rms=\(String(format: "%.4f", level)) handsFree=\(wasHandsFree)")
        guard held > deps.minDuration, level > deps.minLevel else {
            Log.dictation.notice("discarded: too short or silent")
            set(.idle)
            onEvent(.finished)
            return
        }

        set(.processing)
        // Insert where the cursor is *now* — after a long hands-free session you may have switched apps.
        let atStop = deps.context.capture()
        let ctx = atStop.isSecure ? context : atStop
        let settings = deps.settings()
        // Feed whisper your dictionary + the words near the cursor so it spells names your way.
        let prompt = Self.prompt(vocabulary: settings.vocabulary, before: ctx.before)

        pipeline = Task { @MainActor [self] in
            defer { onEvent(.finished) }
            await process(samples, held: held, prompt: prompt, ctx: ctx, secureAtStop: atStop.isSecure, settings: settings)
        }
    }

    static func prompt(vocabulary: [String], before: String) -> String {
        (vocabulary.joined(separator: ", ") + ". " + String(before.suffix(200)))
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    }

    // MARK: Pipeline

    private func process(_ samples: [Float], held: TimeInterval, prompt: String, ctx: ScreenContext,
                         secureAtStop: Bool, settings: DictationSettings) async {
        do {
            let started = deps.now()
            let raw = try await deps.engine.transcribe(samples: samples, language: settings.language, prompt: prompt)
            Log.dictation.notice("transcript (\(settings.language, privacy: .public)): \(raw, privacy: .private)")
            guard !raw.isEmpty else { set(.idle); return }
            let asrTime = deps.now().timeIntervalSince(started)
            // Instant rule-based cleanup always; the on-device model is an optional (slow) extra pass.
            let corrected = VocabularyCorrector.correct(raw, entries: Vocabulary.entries(for: settings.vocabulary))
            var cleaned = RuleCleaner.clean(corrected, context: ctx)
            if settings.aiCleanup, !cleaned.isEmpty { cleaned = await deps.aiClean(cleaned, ctx) }
            guard !cleaned.isEmpty else { set(.idle); return }
            let final = Inserter.fitToCursor(cleaned, context: ctx)

            if secureAtStop {
                // Never type dictation into a password field.
                deps.inserter.copyToClipboard(final)
                Log.dictation.notice("password field focused at stop; copied to clipboard instead")
                flash(.failed(.secureFieldAtStop))
            } else if deps.inserter.canInsert {
                deps.inserter.insert(final)
                Log.dictation.notice("pasted: \(final, privacy: .private)")
                flash(.inserted)
            } else {
                // macOS silently drops synthetic ⌘V from untrusted apps — leave the text on the clipboard instead.
                deps.inserter.copyToClipboard(final)
                Log.dictation.notice("paste blocked (no Accessibility); copied to clipboard")
                fail(.accessibilityMissing)
            }
            // Whatever was said into a password field stays out of the history file.
            guard !secureAtStop else { return }
            deps.saveHistory(HistoryRecord(
                time: deps.now(), app: ctx.bundleID, raw: raw, cleaned: cleaned, lang: settings.language,
                audioSec: held, asrSec: asrTime, totalSec: deps.now().timeIntervalSince(started)))
            onEvent(.historyChanged)
        } catch {
            Log.dictation.error("error: \(error.localizedDescription, privacy: .public)")
            fail(.transcription(error.localizedDescription))
        }
    }

    // MARK: State

    private func set(_ new: DictationState) {
        state = new
        onEvent(.state(new))
    }

    /// Shows ✓ / ✕ on the bar for a moment, then returns to idle (unless something else took over).
    private func flash(_ new: DictationState) {
        set(new)
        deps.schedule(deps.flashDuration) { [weak self] in
            guard let self, self.state == new else { return }
            self.set(.idle)
        }
    }

    private func fail(_ failure: DictationFailure) {
        flash(.failed(failure))
        if let message = failure.notice { onEvent(.notice(message)) }
    }
}
